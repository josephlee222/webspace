// Command wsd is the 3D Webspace server.
//
//	wsd serve                         uses ./wsd.toml if present, else ./spaces
//	wsd serve --config /etc/wsd.toml
//	wsd serve --dir ./spaces --listen :8080
//	wsd validate samples/plaza
//	wsd build samples/starter
//	wsd logic test samples/quiz samples/quiz/tests/full_game.json
//	wsd version
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"sort"
	"syscall"
	"time"

	"github.com/josephlee222/webspace/server/internal/admin"
	"github.com/josephlee222/webspace/server/internal/audit"
	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/avatars"
	"github.com/josephlee222/webspace/server/internal/certs"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/crash"
	"github.com/josephlee222/webspace/server/internal/creator"
	"github.com/josephlee222/webspace/server/internal/handover"
	"github.com/josephlee222/webspace/server/internal/health"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/moderation"
	"github.com/josephlee222/webspace/server/internal/modstate"
	"github.com/josephlee222/webspace/server/internal/room"
	"github.com/josephlee222/webspace/server/internal/rt"
	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/site"
	"github.com/josephlee222/webspace/server/internal/space"
	"github.com/josephlee222/webspace/server/internal/store"
	repoversion "github.com/josephlee222/webspace/server/internal/version"
	"github.com/josephlee222/webspace/server/internal/webapp"
	protogo "github.com/josephlee222/webspace/server/proto"
)

// reloadInterval is how often serve checks wsd.toml and data_dir for changes.
const reloadInterval = 2 * time.Second

// version is what this build reports: release builds set it with -ldflags "-X
// main.version=..."; a plain build reports the repository's VERSION with
// "-dev" (internal/version).
var version = repoversion.Dev

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	if len(args) == 0 {
		usage(stderr)
		return 2
	}
	switch args[0] {
	case "serve":
		return serve(args[1:], stderr)
	case "validate":
		return validate(args[1:], stdout, stderr)
	case "build":
		return buildCmd(args[1:], stdout, stderr)
	case "picture":
		return pictureCmd(args[1:], stdout, stderr)
	case "logic":
		return logicCmd(args[1:], stdout, stderr)
	case "data":
		return dataCmd(args[1:], stdout, stderr)
	case "health":
		return healthCmd(args[1:], stdout, stderr)
	case "creator":
		return creatorCmd(args[1:], stdout, stderr)
	case "creator-build": // the build worker's child process (internal)
		return creatorBuildCmd(args[1:], stdout, stderr)
	case "version", "--version", "-v":
		fmt.Fprintln(stdout, "wsd", version)
		return 0
	case "help", "--help", "-h":
		usage(stdout)
		return 0
	default:
		fmt.Fprintf(stderr, "wsd: unknown command %q\n", args[0])
		usage(stderr)
		return 2
	}
}

func usage(w io.Writer) {
	fmt.Fprint(w, `Usage:
  wsd serve [--config FILE] [--dir PATH] [--listen ADDR]
                                           serve space folders (reloads on change);
                                           WSD_CONFIG=FILE also selects the config
  wsd validate [--saved FILE [--as PATH]] DIR...
                                           check space folders: manifest, files,
                                           extensions, content budgets and logic;
                                           --saved also says what the rules do to
                                           the saved data in a store file
  wsd build [--check] [--out DIR] SOURCE...
                                           build voxel space sources (voxspace.json
                                           and .vox files) into scene.glb,
                                           space.json and logic files, then check
                                           them like validate; --out builds into
                                           another folder with the files it serves;
                                           --check writes nothing and fails when
                                           committed space.json or logic files (or
                                           files in --out) are out of date
  wsd picture [--check] MODEL.vox OUT.png ... | SPACE...
                                           draw .vox models as small isometric
                                           pictures (wsd picture --help), or a
                                           space folder's blueprints
  wsd logic test DIR SCRIPT.json           play a script of fake players against
                                           the space's rules and print the state
                                           after each step (exit 1 on a failed
                                           expectation)
  wsd health [--url URL]                   ask a running wsd whether it is healthy
                                           (default http://127.0.0.1:8080/healthz);
                                           exit 1 when it is not (container checks)
  wsd data [--config FILE | --store FILE] list|players|show|export|import|reset|backup ...
                                           look at, export, import and reset
                                           saved data (wsd data --help)
  wsd creator [--config FILE] list|invite|add|revoke|delete|restore ...
                                           look after creator spaces and creators
                                           ([creator] in wsd.toml; wsd creator --help)
  wsd version                              print the version
`)
}

func serve(args []string, stderr io.Writer) int {
	fl := flag.NewFlagSet("serve", flag.ContinueOnError)
	fl.SetOutput(stderr)
	cfgFile := fl.String("config", "", "wsd.toml to load (default: ./wsd.toml when it exists)")
	dir := fl.String("dir", config.DefaultDataDir, "folder that holds the space folders (without a config file)")
	listen := fl.String("listen", "", "address to listen on (overrides the config; default "+config.DefaultListen+")")
	if err := fl.Parse(args); err != nil {
		return 2
	}
	set := map[string]bool{}
	fl.Visit(func(f *flag.Flag) { set[f.Name] = true })

	log := slog.New(slog.NewTextHandler(stderr, nil))

	// WSD_CONFIG lets a container host (Coolify, Docker) pick a config
	// without changing the image's command; it wins over --dir.
	if *cfgFile == "" {
		*cfgFile = os.Getenv("WSD_CONFIG")
	}
	if *cfgFile == "" && !set["dir"] {
		if _, err := os.Stat("wsd.toml"); err == nil {
			*cfgFile = "wsd.toml"
		}
	}
	addr := config.DefaultListen
	opts := handlerOptions{Realtime: config.Default("").Realtime, Store: config.Default(*dir).Store,
		Reports: config.Default(*dir).Reports}
	var tlsCfg config.TLS
	if *cfgFile != "" {
		cfg, err := config.Load(*cfgFile)
		if err != nil {
			log.Error("cannot load config", "err", err)
			return 1
		}
		addr = cfg.Listen
		opts = handlerOptions{Realtime: cfg.Realtime, Admin: cfg.Admin, Crash: cfg.Crash, Avatars: cfg.Avatars,
			Store: cfg.Store, Reports: cfg.Reports, Creator: cfg.Creator}
		tlsCfg = cfg.TLS
	}
	if *listen != "" {
		addr = *listen
	}

	h, err := site.New(log, *cfgFile, *dir)
	if err != nil {
		log.Error("cannot load spaces", "err", err)
		return 1
	}
	defer h.Close()
	switch app, err := webapp.Embedded(); {
	case err == nil:
		h.SetWebApp(app)
		log.Info("browser app", "version", app.Version(), "mb", app.Bytes()>>20)
	case errors.Is(err, webapp.ErrNone):
		log.Info("browser app not in this build: pages offer only the installed app")
	default:
		log.Error("browser app is broken", "err", err)
		return 1
	}
	for _, sp := range h.Spaces() {
		log.Info("space", "path", sp.Path, "dir", sp.Dir)
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go h.Watch(ctx, reloadInterval)

	opts.Context = ctx
	handler, rooms, err := newHandler(log, h, opts)
	if err != nil {
		log.Error("cannot set up the server", "err", err)
		return 1
	}
	srv := &http.Server{
		Addr:              addr,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
		MaxHeaderBytes:    64 << 10,
	}
	servers := []*http.Server{srv}
	errc := make(chan error, 2)

	if tlsCfg.Enabled() {
		_, port, _ := net.SplitHostPort(addr)
		setup, err := certs.New(tlsCfg, certs.Options{Log: log, HTTPSPort: port})
		if err != nil {
			log.Error("cannot set up TLS", "err", err)
			return 1
		}
		srv.TLSConfig = setup.TLS
		if tlsCfg.HTTPListen != "off" {
			hs := &http.Server{
				Addr:              tlsCfg.HTTPListen,
				Handler:           setup.HTTP,
				ReadHeaderTimeout: 10 * time.Second,
				IdleTimeout:       30 * time.Second,
				MaxHeaderBytes:    16 << 10,
			}
			servers = append(servers, hs)
			go func() {
				log.Info("wsd redirecting to https", "listen", hs.Addr)
				errc <- hs.ListenAndServe()
			}()
		}
		go func() {
			log.Info("wsd serving https", "version", version, "listen", addr)
			errc <- srv.ListenAndServeTLS("", "")
		}()
		if tlsCfg.ACME {
			certs.Warm(ctx, setup, tlsCfg.Domains, log)
		}
	} else {
		go func() {
			log.Info("wsd serving", "version", version, "listen", addr)
			errc <- srv.ListenAndServe()
		}()
	}

	code := 0
	select {
	case err := <-errc:
		if !errors.Is(err, http.ErrServerClosed) {
			log.Error("server stopped", "err", err)
			code = 1
		}
	case <-ctx.Done():
		log.Info("shutting down")
	}
	// Tell room members first ("Restarting, back in a moment"), then kick
	// them (ServerShutdown) so clients reconnect instead of waiting for a
	// timeout; Shutdown does not wait for hijacked WebSocket connections.
	rooms.Shutdown(room.ShutdownGrace)
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	for _, s := range servers {
		if err := s.Shutdown(shutdownCtx); err != nil {
			log.Error("shutdown", "err", err)
			code = 1
		}
	}
	return code
}

// healthCmd asks a running wsd's /healthz, for container health checks in
// images without a shell or curl.
func healthCmd(args []string, stdout, stderr io.Writer) int {
	fl := flag.NewFlagSet("health", flag.ContinueOnError)
	fl.SetOutput(stderr)
	url := fl.String("url", "http://127.0.0.1:8080"+health.Path, "the /healthz address of the wsd to ask")
	if err := fl.Parse(args); err != nil {
		return 2
	}
	c := http.Client{Timeout: 4 * time.Second}
	resp, err := c.Get(*url)
	if err != nil {
		fmt.Fprintln(stderr, "wsd health:", err)
		return 1
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<10))
	fmt.Fprint(stdout, string(body))
	if resp.StatusCode != http.StatusOK {
		return 1
	}
	return 0
}

// handlerOptions are the wsd.toml sections newHandler reads.
type handlerOptions struct {
	Realtime config.Realtime
	Admin    config.Admin
	Crash    config.Crash
	Avatars  config.Avatars
	// Store keeps saved logic variables; an empty Path saves nothing.
	Store config.Store
	// Reports from the app's person card (on unless enabled = false).
	Reports config.Reports
	// Creator turns on the creator API (off unless enabled = true).
	Creator config.Creator
	// Builder builds creator drafts; nil: wsd itself in a child process.
	Builder creator.Builder
	// Context ends background work (the creator janitor); nil: never.
	Context context.Context
}

// newHandler routes the session API, the realtime socket, the admin page,
// crash reports and shared avatars (when enabled) to their packages and
// everything else to the site.
func newHandler(log *slog.Logger, h *site.Site, o handlerOptions) (http.Handler, *room.Manager, error) {
	rtc := o.Realtime
	var creators *creator.Service // set below when [creator] is on
	ropt := room.Options{Logic: h.Logic, Roles: func(key string) room.Role { return room.RoleNamed(h.Role(key)) },
		Throwaway: func(space string) bool { return creators != nil && creators.IsDraft(space) },
		Places:    func(space string) map[string]room.Place { return placesOf(h.Spawns(space)) }}
	if o.Store.Path != "" {
		// Opened when a space with saved variables first opens a room;
		// rooms.Close writes what is left and closes it.
		ropt.Saved = saved.New(saved.Config{Path: o.Store.Path, MaxMB: o.Store.MaxMB, Log: log,
			BackupDir:   o.Store.BackupDir,
			BackupEvery: time.Duration(o.Store.BackupEveryHours * float64(time.Hour)),
			BackupKeep:  o.Store.BackupKeep})
	}
	// Bans, granted roles and mutes ride in the saved data file, so they
	// outlast a restart and its backups keep them.
	mc := modstate.Config{Log: log}
	if ropt.Saved != nil {
		mc.Open = ropt.Saved.Store
	}
	mod := modstate.New(mc)
	ropt.Mod = mod
	rooms := room.NewManager(log, ropt)
	sessions := auth.New(log, auth.RulesFunc(func(p string) (config.Space, bool) {
		sp, _, ok := h.Lookup(p)
		return sp, ok
	}))
	sessions.Banned = func(k string) bool { return h.Banned(k) || rooms.Banned(k) }
	sessions.BannedAddr = rooms.BannedAddr
	sessions.Saves = h.Saves
	sessions.TrustProxy = rtc.TrustProxy
	// Sessions per address: room for reconnects on top of the sockets allowed.
	sessions.PerAddress = max(2*rtc.MaxConnsPerIP, auth.MinPerAddress)
	mux := http.NewServeMux()
	if o.Avatars.Enabled {
		store, err := avatars.New(avatars.Config{
			Log: log, Dir: o.Avatars.Dir, QuotaBytes: int64(o.Avatars.QuotaMB) << 20,
			PerHour: o.Avatars.PerHour, TrustProxy: rtc.TrustProxy, Auth: sessions,
		})
		if err != nil {
			return nil, nil, fmt.Errorf("shared avatars: %w", err)
		}
		store.Register(mux)
		sessions.Avatars = avatars.Path
		files, bytes := store.Usage()
		log.Info("shared avatars on", "dir", o.Avatars.Dir, "files", files, "mb", bytes>>20)
	}
	sessions.Register(mux)
	handover.New(handover.Config{TrustProxy: rtc.TrustProxy}).Register(mux)
	if o.Creator.Enabled {
		svc, err := newCreator(log, h, o, ropt.Saved, rooms, sessions)
		if err != nil {
			return nil, nil, fmt.Errorf("creator: %w", err)
		}
		creators = svc
		svc.Register(mux)
	}
	mux.Handle("GET "+config.Reserved[1], rt.New(rt.Config{
		Log: log, Auth: sessions, Rooms: rooms, Banned: h.Banned,
		MaxConnsPerIP: rtc.MaxConnsPerIP, TrustProxy: rtc.TrustProxy, SharedAvatars: o.Avatars.Enabled,
		Spaces: func(p string) (room.Space, bool) {
			sp, m, ok := h.Lookup(p)
			if !ok {
				return room.Space{}, false
			}
			b := space.DefaultBounds
			if m != nil {
				b = m.Bounds
			}
			return room.Space{Path: sp.Path, MaxUsers: sp.MaxUsers, Bounds: protogo.Bounds{Min: b[0], Max: b[1]}}, true
		},
	}))
	actions := audit.New(nil) // Recent actions on the admin page
	mcfg := moderation.Config{Log: log, Auth: sessions, Rooms: rooms, Roles: func() ([]string, []string) {
		return mergeRoles(h, mod)
	}, PerHour: o.Reports.PerHour, Audit: actions}
	hc := health.Config{Version: version, Stalled: rooms.Stalled}
	if ropt.Saved != nil {
		hc.Store = ropt.Saved.OpenError
	}
	acfg := admin.Config{
		Log: log, Token: o.Admin.Token, Version: version, Rooms: rooms,
		Spaces: h.Spaces, Reload: h.Reload, Mod: mod, Roles: h.Roles,
		TrustProxy: rtc.TrustProxy, Broadcast: rooms.Broadcast, Stats: rooms,
		Audit: actions, Players: rooms.Players, TickRate: rooms.TickRate(), Builds: rooms, Logic: h.Logic,
		Health: func() health.Answer { return health.Check(hc) },
		Summary: func(p string) (admin.SpaceSummary, bool) {
			sum, ok := h.Summary(p)
			return admin.SpaceSummary{Title: sum.Title, Description: sum.Description, Thumbnail: sum.Thumbnail,
				Hidden: sum.Hidden, Bytes: sum.Bytes}, ok
		},
		Check: func(p string) admin.SpaceCheck {
			c, _ := h.Check(p)
			return admin.SpaceCheck{Problem: c.Problem, Logic: c.Logic, MinApp: c.MinApp}
		},
	}
	if h.HasConfig() {
		acfg.TokenNow = h.AdminToken // Reload config re-reads it
		acfg.Preview = h.Preview
	}
	if o.Reports.On() {
		reports, err := moderation.NewReports(o.Reports.File)
		if err != nil {
			return nil, nil, fmt.Errorf("reports: %w", err)
		}
		mcfg.Reports, acfg.Reports = reports, reports
	}
	moderation.New(mcfg).Register(mux)
	if ropt.Saved != nil {
		acfg.Saved = ropt.Saved.Data()
	}
	if creators != nil {
		acfg.Creator = creators
	}
	admin.New(acfg).Register(mux)
	if crc := o.Crash; crc.Enabled {
		store, err := crash.New(crash.Config{Log: log, Dir: crc.Dir, MaxReports: crc.MaxReports,
			PerHour: crc.PerHour, TrustProxy: rtc.TrustProxy})
		if err != nil {
			return nil, nil, fmt.Errorf("crash reports: %w", err)
		}
		store.Register(mux)
		log.Info("crash reports on", "dir", crc.Dir)
	}

	mux.Handle(health.Path, health.Handler(hc))
	mux.Handle("GET "+site.SpacesPath, h.SpacesHandler(rooms.Players))
	mux.Handle("/", h)
	return mux, rooms, nil
}

// mergeRoles lists the wsd.toml roles with the ones granted on the admin
// page, for GET /api/roles: a key appears once, with its higher role.
func mergeRoles(h *site.Site, mod *modstate.State) (owners, moderators []string) {
	owners, moderators = h.Roles()
	role := map[string]string{}
	for _, k := range moderators {
		role[k] = modstate.RoleModerator
	}
	for _, k := range owners {
		role[k] = modstate.RoleOwner
	}
	for _, g := range mod.Grants() {
		if role[g.Key] != modstate.RoleOwner {
			role[g.Key] = g.Role
		}
	}
	owners, moderators = []string{}, []string{}
	for k, r := range role {
		if r == modstate.RoleOwner {
			owners = append(owners, k)
		} else {
			moderators = append(moderators, k)
		}
	}
	sort.Strings(owners)
	sort.Strings(moderators)
	return owners, moderators
}

// validate checks each space folder and prints one line per folder plus one
// line per problem. Exit code 1 if any folder has a problem.
func validate(args []string, stdout, stderr io.Writer) int {
	fl := flag.NewFlagSet("validate", flag.ContinueOnError)
	fl.SetOutput(stderr)
	storeFile := fl.String("saved", "", "store file (logic.db) to check saved variables against")
	as := fl.String("as", "", "the space's path on the server, with --saved (default: /FOLDER)")
	if err := fl.Parse(args); err != nil {
		return 2
	}
	args = fl.Args()
	if len(args) == 0 {
		fmt.Fprintln(stderr, "wsd validate: give at least one space folder")
		return 2
	}
	if *as != "" && len(args) > 1 {
		fmt.Fprintln(stderr, "wsd validate: --as takes one space folder")
		return 2
	}
	var st store.Store
	if *storeFile != "" {
		b, err := store.Open(*storeFile, true)
		if err != nil {
			fmt.Fprintf(stderr, "wsd validate: --saved %s: %v (a running wsd keeps it locked: check a backup)\n", *storeFile, err)
			return 1
		}
		defer b.Close()
		st = b
	}
	code := 0
	for _, dir := range args {
		if !validateOne(dir, stdout, stderr) {
			code = 1
			continue
		}
		if st != nil && !checkSaved(st, dir, *as, stdout, stderr) {
			code = 1
		}
	}
	return code
}

// validateOne checks one space folder and prints the result (wsd validate,
// and wsd build after building).
func validateOne(dir string, stdout, stderr io.Writer) bool {
	rep, err := space.Validate(dir)
	if err != nil {
		fmt.Fprintf(stderr, "FAIL %s: %v\n", dir, err)
		return false
	}
	if !rep.OK() {
		fmt.Fprintf(stderr, "FAIL %s\n", dir)
		for _, p := range rep.Problems {
			fmt.Fprintf(stderr, "  - %s\n", p)
		}
		printBudgets(stderr, rep)
		return false
	}
	fmt.Fprintf(stdout, "ok   %s: %q, scene %d bytes\n", dir, rep.Manifest.Title, rep.SceneBytes)
	printBudgets(stdout, rep)
	return true
}

// checkSaved prints what a space's rules will do to its saved data.
func checkSaved(st store.Store, dir, as string, stdout, stderr io.Writer) bool {
	p, problems, err := space.LoadLogic(dir)
	if err != nil || len(problems) > 0 || p == nil {
		return err == nil && len(problems) == 0 // no logic: nothing saved; problems were printed above
	}
	if as == "" {
		abs, _ := filepath.Abs(dir)
		as = "/" + filepath.Base(abs)
	}
	notes, err := saved.Check(st, as, p)
	if err != nil {
		fmt.Fprintf(stderr, "     saved data of %s: %v\n", as, err)
		return false
	}
	if len(notes) == 0 {
		fmt.Fprintf(stdout, "     saved data of %s: nothing changes\n", as)
	}
	for _, n := range notes {
		fmt.Fprintf(stdout, "     saved data of %s: %s\n", as, n)
	}
	return true
}

// printBudgets prints one line per measured file: used / budget.
func printBudgets(w io.Writer, rep *space.Report) {
	for _, b := range rep.Budgets {
		fmt.Fprintf(w, "     %-14s %-7s download %s/%s  triangles %d/%d  draw calls %d/%d  textures %s/%s\n",
			b.Label, b.Tier.Name,
			space.MiB(b.Bytes), space.MiB(b.Tier.Download),
			b.Stats.Triangles, b.Tier.Triangles,
			b.Stats.DrawCalls, b.Tier.DrawCalls,
			space.MiB(b.Stats.TextureBytes), space.MiB(b.Tier.TextureBytes))
	}
	for _, n := range rep.Notes {
		fmt.Fprintf(w, "     note: %s\n", n)
	}
}

// logicCmd runs "wsd logic test DIR SCRIPT".
func logicCmd(args []string, stdout, stderr io.Writer) int {
	if len(args) != 3 || args[0] != "test" {
		fmt.Fprintln(stderr, "usage: wsd logic test DIR SCRIPT.json")
		return 2
	}
	dir, scriptFile := args[1], args[2]
	p, problems, err := space.LoadLogic(dir)
	if err != nil {
		fmt.Fprintf(stderr, "FAIL %s: %v\n", dir, err)
		return 1
	}
	if len(problems) > 0 {
		fmt.Fprintf(stderr, "FAIL %s: logic has problems\n", dir)
		for _, pr := range problems {
			fmt.Fprintf(stderr, "  - %s\n", pr)
		}
		return 1
	}
	if p == nil {
		fmt.Fprintf(stderr, "FAIL %s: the space has no logic (space.json \"logic\")\n", dir)
		return 1
	}
	script, err := os.ReadFile(scriptFile)
	if err != nil {
		fmt.Fprintf(stderr, "FAIL %v\n", err)
		return 1
	}
	fails, err := logic.RunScriptWith(p, script, stdout, logic.ScriptOptions{NewStore: saved.NewScriptStore})
	if err != nil {
		fmt.Fprintf(stderr, "FAIL %s: %v\n", scriptFile, err)
		return 1
	}
	if fails > 0 {
		return 1
	}
	return 0
}
