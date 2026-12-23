package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"os"
	"strconv"
	"strings"
	"text/tabwriter"
	"time"

	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/creator"
	"github.com/josephlee222/webspace/server/internal/gltfstat"
	"github.com/josephlee222/webspace/server/internal/room"
	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/site"
	"github.com/josephlee222/webspace/server/internal/space"
)

// newCreator makes the creator service ([creator] on) and adds its spaces
// to the site.
func newCreator(log *slog.Logger, h *site.Site, o handlerOptions, reg *saved.Registry, rooms *room.Manager,
	sessions *auth.Service) (*creator.Service, error) {
	builder := o.Builder
	if builder == nil {
		exe, err := os.Executable()
		if err != nil {
			return nil, fmt.Errorf("finding wsd for the build worker: %w", err)
		}
		builder = creator.ExecBuilder{Path: exe}
	}
	cfg := creator.Config{
		Log: log, Settings: o.Creator, Builder: builder, Sessions: sessions, TrustProxy: o.Realtime.TrustProxy,
		Owner:    func(key string) bool { return rooms.Role(key) == room.RoleOwner },
		Creators: h.Creators,
		Taken:    h.Taken,
		Changed: func() {
			if _, err := h.Reload(); err != nil {
				log.Warn("reload after a creator change", "err", err)
			}
		},
		SpaceUpdated: func(p string) { rooms.SpaceUpdated(p) },
		StandIns:     rooms.SetStandIns,
		Muted:        rooms.Muted,
		Banned:       func(k string) bool { return h.Banned(k) || rooms.Banned(k) },
	}
	if reg != nil {
		cfg.SavedCheck = func(spacePath, dir string) ([]string, error) {
			p, problems, err := space.LoadLogic(dir)
			if err != nil || len(problems) > 0 || p == nil {
				return nil, err
			}
			st, err := reg.Store()
			if err != nil {
				return nil, err
			}
			return saved.Check(st, spacePath, p)
		}
	}
	svc, err := creator.New(cfg)
	if err != nil {
		return nil, err
	}
	if err := h.SetExtra(svc); err != nil {
		return nil, err
	}
	ctx := o.Context
	if ctx == nil {
		ctx = context.Background()
	}
	go svc.Janitor(ctx)
	log.Info("creator API on", "dir", o.Creator.Dir, "prefix", o.Creator.Prefix)
	return svc, nil
}

// placesOf hands a space's spawn points to its rooms, the one people arrive at
// as "".
func placesOf(spawns map[string]gltfstat.Spawn, first string) map[string]room.Place {
	out := make(map[string]room.Place, len(spawns)+1)
	for n, p := range spawns {
		out[n] = room.Place(p)
	}
	if p, ok := out[first]; ok {
		out[""] = p
	}
	return out
}

// creatorBuildCmd is the build worker's child process: it builds SOURCE
// into the empty folder OUT and prints the report as JSON.
func creatorBuildCmd(args []string, stdout, stderr io.Writer) int {
	if len(args) != 2 {
		fmt.Fprintln(stderr, "wsd creator-build SOURCE OUT (run by wsd's build worker)")
		return 2
	}
	rep := creator.BuildInto(args[0], args[1])
	if err := json.NewEncoder(stdout).Encode(rep); err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	return 0
}

const creatorHelp = `Usage: wsd creator [--config FILE] COMMAND
Looks after creator spaces and creators in [creator] dir. A running wsd
sees the changes within a few seconds.

  list                         creator spaces, creators and open invites
  invite [--uses N] [--days D] [--host HOST]
                               make an invite link (default one use, 7 days)
  add KEY                      make KEY a creator
  revoke KEY                   take the creator role from KEY and its spaces
                               offline (restorable for 7 days)
  delete ID                    take a space offline (restorable for 7 days)
  restore ID                   bring a deleted space back
`

// creatorCmd is `wsd creator`.
func creatorCmd(args []string, stdout, stderr io.Writer) int {
	fl := flag.NewFlagSet("creator", flag.ContinueOnError)
	fl.SetOutput(stderr)
	fl.Usage = func() { fmt.Fprint(stderr, creatorHelp) }
	cfgFile := fl.String("config", "", "wsd.toml (default: WSD_CONFIG, then ./wsd.toml)")
	if err := fl.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return 0
		}
		return 2
	}
	if *cfgFile == "" {
		*cfgFile = os.Getenv("WSD_CONFIG")
	}
	if *cfgFile == "" {
		*cfgFile = "wsd.toml"
	}
	cfg, err := config.Load(*cfgFile)
	if err != nil {
		fmt.Fprintln(stderr, "wsd creator:", err)
		return 1
	}
	if !cfg.Creator.Enabled {
		fmt.Fprintln(stderr, "wsd creator: [creator] enabled = true is not set in", *cfgFile)
		return 1
	}
	owners := map[string]bool{}
	for _, k := range cfg.Roles.Owner {
		owners[k] = true
	}
	svc, err := creator.New(creator.Config{Settings: cfg.Creator, Creators: func() []string { return cfg.Roles.Creator },
		Owner: func(k string) bool { return owners[k] }})
	if err != nil {
		fmt.Fprintln(stderr, "wsd creator:", err)
		return 1
	}
	rest := fl.Args()
	if len(rest) == 0 {
		fmt.Fprint(stderr, creatorHelp)
		return 2
	}
	admin := creator.Actor{Admin: true}
	one := func(f func(string) error) int {
		if len(rest) != 2 {
			fmt.Fprint(stderr, creatorHelp)
			return 2
		}
		if err := f(rest[1]); err != nil {
			fmt.Fprintln(stderr, "wsd creator:", err)
			return 1
		}
		fmt.Fprintln(stdout, "done")
		return 0
	}
	switch rest[0] {
	case "list":
		return creatorList(svc, stdout, stderr)
	case "invite":
		return creatorInvite(svc, rest[1:], cfg, stdout, stderr)
	case "add":
		return one(svc.AddCreator)
	case "revoke":
		return one(func(k string) error {
			n, err := svc.Revoke(k)
			if err == nil && n > 0 {
				fmt.Fprintf(stdout, "%d spaces taken offline\n", n)
			}
			return err
		})
	case "delete":
		return one(func(id string) error { return svc.Delete(admin, id) })
	case "restore":
		return one(func(id string) error { return svc.Restore(admin, id) })
	default:
		fmt.Fprintf(stderr, "wsd creator: unknown command %q\n", rest[0])
		fmt.Fprint(stderr, creatorHelp)
		return 2
	}
}

func creatorList(svc *creator.Service, stdout, stderr io.Writer) int {
	tw := tabwriter.NewWriter(stdout, 0, 4, 2, ' ', 0)
	fmt.Fprintln(tw, "SPACE\tID\tLIVE\tREVISIONS\tCREATOR\tSTATE")
	for _, m := range svc.Store().All() {
		state := "online"
		if m.Deleted != nil {
			state = "deleted " + m.Deleted.Format(time.DateOnly)
		} else if m.Live == 0 {
			state = "not published"
		}
		who := m.Creator
		if who == "" {
			who = "(admin)"
		}
		fmt.Fprintf(tw, "%s\t%s\t%d\t%d\t%s\t%s\n", m.Path, m.ID, m.Live, len(m.Revisions), who, state)
	}
	tw.Flush()
	creators, invites, err := svc.List()
	if err != nil {
		fmt.Fprintln(stderr, "wsd creator:", err)
		return 1
	}
	fmt.Fprintln(stdout)
	tw = tabwriter.NewWriter(stdout, 0, 4, 2, ' ', 0)
	fmt.Fprintln(tw, "CREATOR\tFROM\tSPACES")
	for _, c := range creators {
		fmt.Fprintf(tw, "%s\t%s\t%d\n", c.Key, c.From, c.Spaces)
	}
	tw.Flush()
	fmt.Fprintln(stdout)
	tw = tabwriter.NewWriter(stdout, 0, 4, 2, ' ', 0)
	fmt.Fprintln(tw, "INVITE\tUSED\tEXPIRES")
	for _, i := range invites {
		uses := "any"
		if i.Uses > 0 {
			uses = strconv.Itoa(i.Uses)
		}
		fmt.Fprintf(tw, "%s\t%d of %s\t%s\n", i.ID, i.Used, uses, i.Expires.Format(time.DateTime))
	}
	tw.Flush()
	return 0
}

func creatorInvite(svc *creator.Service, args []string, cfg *config.Config, stdout, stderr io.Writer) int {
	fl := flag.NewFlagSet("invite", flag.ContinueOnError)
	fl.SetOutput(stderr)
	uses := fl.Int("uses", 1, "how many people can use it (0: any number)")
	days := fl.Int("days", 7, "days until it expires (1 to 30)")
	host := fl.String("host", "", "the server's address as people type it (default: the first tls.domains entry)")
	if err := fl.Parse(args); err != nil {
		return 2
	}
	if *host == "" && len(cfg.TLS.Domains) > 0 {
		*host = cfg.TLS.Domains[0]
	}
	inv, code, err := svc.MakeInvite("command line", *uses, *days)
	if err != nil {
		fmt.Fprintln(stderr, "wsd creator:", err)
		return 1
	}
	if *host == "" {
		*host = "<host>"
	}
	fmt.Fprintf(stdout, "invite %s, expires %s\n", inv.ID, inv.Expires.Format(time.DateTime))
	fmt.Fprintln(stdout, creator.InviteLink(strings.TrimSuffix(*host, "/"), code))
	return 0
}
