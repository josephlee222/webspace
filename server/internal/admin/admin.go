// Package admin serves wsd's admin page at /admin: open rooms and their
// users, kicks, bans, roles and mutes, saved data, reports and a config
// reload. Every list in its JSON answers is [] when empty, never null.
//
// Access: a request is let in when it comes from this machine (a loopback
// address and no proxy headers, so a local reverse proxy does not open it to
// everyone), when it carries the [admin] token as an "Authorization:
// Bearer" header (scripts), or a session cookie from signing in with the
// token (session.go). Changes are POSTs with an X-WSD-Admin header, which a
// cross-site form cannot send.
package admin

import (
	"crypto/subtle"
	"embed"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"runtime"
	"strconv"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/audit"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/creator"
	"github.com/josephlee222/webspace/server/internal/health"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/modstate"
	"github.com/josephlee222/webspace/server/internal/room"
)

// Prefix is the URL path of the admin page.
var Prefix = config.Reserved[2]

// CSRFHeader must be present on every POST.
const CSRFHeader = "X-WSD-Admin"

//go:embed web
var webFS embed.FS

// Rooms is the part of room.Manager the admin page uses.
type Rooms interface {
	Details() []room.Detail
	Bans() []room.Ban
	Ban(key string, d time.Duration, address bool, reason, by string) (room.Ban, error)
	Unban(key string) error
	Kick(space string, instance uint16, id uint32)
	KickWith(space string, instance uint16, id uint32, reason string)
	Message(space string, instance uint16, id uint32, text string) bool
	CloseRoom(space string, instance uint16, reason string) bool
	PeakToday() int
	LogicDebug(space string, instance uint16) (room.LogicDebug, bool)
	Counters() (ticks, snapshotBytes uint64)
}

// Config wires the admin page to the rest of wsd.
type Config struct {
	Log   *slog.Logger
	Token string // [admin] token; "" = local only
	// TokenNow gives the token as wsd.toml has it now (re-read on Reload
	// config); nil: Token. A changed token signs every session out.
	TokenNow func() string
	// TrustProxy reads the client address from proxy headers for the
	// sign-in limit ([realtime] trust_proxy).
	TrustProxy bool
	// Broadcast sends a server chat line to the rooms of a space ("" for
	// all) and returns how many got it (room.Manager.Broadcast).
	Broadcast func(space, text string) int
	// Stats adds the room side of GET /admin/api/stats; nil: zeros.
	Stats   StatsSource
	Version string
	Rooms   Rooms
	Spaces  func() []config.Space
	Reload  func() (bool, error)
	Saved   SavedData        // nil: no [store]
	Reports ReportList       // nil: [reports] off
	Now     func() time.Time // for tests; default time.Now
	// Mod keeps granted roles and space mutes; nil: those routes answer
	// empty lists and refuse changes.
	Mod *modstate.State
	// Roles lists the wsd.toml [roles] keys (site.Site.Roles); nil: none.
	Roles func() (owners, moderators []string)
	// Check is a space's health (site.Site.Check); nil: every space is ok.
	Check func(path string) SpaceCheck
	// Summary describes a space for the Spaces tab (site.Site.Summary);
	// nil: path only.
	Summary func(path string) (SpaceSummary, bool)
	// Health is what /healthz answers (health.Check); nil: not shown.
	Health func() health.Answer
	// Preview lists what Reload config would change (site.Site.Preview);
	// nil: the page reloads without a preview.
	Preview func() ([]string, error)
	// Players counts the people in a space's rooms (room.Manager.Players).
	Players func(space string) int
	// TickRate is the rooms' tick rate, for the tick time budget.
	TickRate int
	// Audit remembers actions for Recent actions; nil: New makes one.
	Audit *audit.Log
	// Builds lists and clears the canvases of open rooms (room.Manager);
	// nil: the Builds tab shows saved builds only.
	Builds BuildRooms
	// Logic is a space's logic (room.Options.Logic), for canvas names and
	// palettes; nil: saved builds are drawn in greys.
	Logic func(space string) (*logic.Program, []string)
	// Creator is the creator store ([creator] on); nil: the Spaces tab
	// shows no creator spaces, creators or invites.
	Creator *creator.Service
}

// SpaceSummary is the Spaces tab's view of a space (site.Summary).
type SpaceSummary struct {
	Title, Description, Thumbnail string
	Hidden                        bool
	Bytes                         int64
}

// SpaceCheck is what a space check found: Problem "" means the space
// serves; MinApp is the oldest app version its logic allows.
type SpaceCheck struct {
	Problem string
	// Logic says why the space's logic is off; the space still serves.
	Logic  string
	MinApp string
}

// Handler serves /admin and /admin/....
type Handler struct {
	cfg      Config
	started  time.Time
	mux      *http.ServeMux
	sessions *sessions
	rate     rateSample
}

// New makes the admin handler.
func New(cfg Config) *Handler {
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	if cfg.Log == nil {
		cfg.Log = slog.New(slog.DiscardHandler)
	}
	if cfg.Audit == nil {
		cfg.Audit = audit.New(cfg.Now)
	}
	h := &Handler{cfg: cfg, started: cfg.Now(), mux: http.NewServeMux(),
		sessions: newSessions()}
	h.mux.HandleFunc("GET "+Prefix+"/api/status", h.status)
	h.mux.HandleFunc("GET "+Prefix+"/api/rooms", h.rooms)
	h.mux.HandleFunc("GET "+Prefix+"/api/bans", h.bans)
	h.mux.HandleFunc("GET "+Prefix+"/api/logic", h.logic)
	h.mux.HandleFunc("POST "+Prefix+"/api/kick", h.kick)
	h.mux.HandleFunc("POST "+Prefix+"/api/ban", h.ban)
	h.mux.HandleFunc("POST "+Prefix+"/api/unban", h.unban)
	h.mux.HandleFunc("POST "+Prefix+"/api/reload", h.reload)
	h.mux.HandleFunc("POST "+Prefix+"/api/broadcast", h.broadcast)
	h.mux.HandleFunc("GET "+Prefix+"/api/stats", h.stats)
	h.mux.HandleFunc("GET "+Prefix+"/metrics", h.metrics)
	h.mux.HandleFunc("POST "+Prefix+"/api/logout", h.logout)
	h.registerPeople()
	h.registerSaved()
	h.registerReports()
	h.registerControl()
	h.registerBuilds()
	h.registerCreator()
	h.mux.HandleFunc("GET "+Prefix+"/{file}", h.static)
	h.mux.HandleFunc("GET "+Prefix+"/{$}", h.static)
	h.mux.HandleFunc("GET "+Prefix, func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, Prefix+"/", http.StatusMovedPermanently)
	})
	return h
}

// Register adds the admin routes to mux.
func (h *Handler) Register(mux *http.ServeMux) {
	mux.Handle(Prefix, h)
	mux.Handle(Prefix+"/", h)
}

// ServeHTTP checks access, then routes.
func (h *Handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	hd := w.Header()
	hd.Set("Cache-Control", "no-store")
	hd.Set("X-Frame-Options", "DENY")
	hd.Set("X-Content-Type-Options", "nosniff")
	hd.Set("Referrer-Policy", "no-referrer")
	hd.Set("Content-Security-Policy", "default-src 'self'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")

	// Open to everyone: signing in, what the page should show, and the
	// sign-in page with its style.
	switch {
	case r.Method == http.MethodPost && r.URL.Path == Prefix+"/api/login":
		h.login(w, r)
		return
	case r.Method == http.MethodGet && r.URL.Path == Prefix+"/api/session":
		h.sessionInfo(w, r)
		return
	case r.Method == http.MethodGet && (r.URL.Path == Prefix+"/admin.css" || r.URL.Path == Prefix+"/login.js"):
		h.serveFile(w, r, strings.TrimPrefix(r.URL.Path, Prefix+"/"))
		return
	}
	// An old /admin?token=... link still signs in once: the token becomes
	// a session and leaves the address bar (and history, and proxy logs).
	if t := r.URL.Query().Get("token"); t != "" && r.Method == http.MethodGet {
		addr := h.clientAddr(r)
		if h.sessions.blocked(addr, h.cfg.Now()) {
			http.Error(w, "too many wrong tokens; try again in a minute", http.StatusTooManyRequests)
			return
		}
		if !h.tokenOK(t) {
			h.sessions.failed(addr, h.cfg.Now())
			h.cfg.Log.Warn("admin: wrong token", "remote", addr)
			http.Error(w, "wrong admin token", http.StatusForbidden)
			return
		}
		h.setSessionCookie(w, r, h.sessions.open(t, h.cfg.Now()), SessionLife)
		http.Redirect(w, r, Prefix+"/", http.StatusSeeOther)
		return
	}
	if !h.allowed(r) {
		// Browsers get the sign-in page; scripts get a plain 403.
		if r.Method == http.MethodGet && r.URL.Path == Prefix {
			http.Redirect(w, r, Prefix+"/", http.StatusMovedPermanently)
			return
		}
		if r.Method == http.MethodGet && r.URL.Path == Prefix+"/" {
			h.serveFile(w, r, "login.html")
			return
		}
		msg := "admin: open this page on the server itself (http://localhost/admin)"
		if h.token() != "" {
			msg = "admin: sign in at " + Prefix + "/, send Authorization: Bearer <token>, or run it on the server itself"
		} else {
			msg += ", or set [admin] token in wsd.toml"
		}
		http.Error(w, msg, http.StatusForbidden)
		return
	}
	if r.Method == http.MethodPost && r.Header.Get(CSRFHeader) == "" {
		http.Error(w, "admin: missing "+CSRFHeader+" header", http.StatusForbidden)
		return
	}
	h.mux.ServeHTTP(w, r)
}

func (h *Handler) allowed(r *http.Request) bool {
	if isLocal(r) {
		return true
	}
	tok := h.token()
	if tok == "" {
		return false
	}
	if a := r.Header.Get("Authorization"); strings.HasPrefix(a, "Bearer ") {
		return h.tokenOK(strings.TrimPrefix(a, "Bearer "))
	}
	if c, err := r.Cookie(sessionCookie); err == nil {
		return h.sessions.valid(c.Value, tok, h.cfg.Now())
	}
	return false
}

func (h *Handler) tokenOK(t string) bool {
	tok := h.token()
	return tok != "" && subtle.ConstantTimeCompare([]byte(t), []byte(tok)) == 1
}

// isLocal reports a request from this machine that no proxy forwarded. A
// reverse proxy on the same host connects from loopback too, but it adds
// one of these headers, so remote users behind it are not let in.
func isLocal(r *http.Request) bool {
	for _, k := range []string{"X-Forwarded-For", "Forwarded", "X-Real-Ip", "X-Forwarded-Host", "Cf-Connecting-Ip"} {
		if r.Header.Get(k) != "" {
			return false
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return false
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

func isHTTPS(r *http.Request) bool {
	return r.TLS != nil || r.Header.Get("X-Forwarded-Proto") == "https"
}

func (h *Handler) static(w http.ResponseWriter, r *http.Request) {
	f := r.PathValue("file")
	if f == "" {
		f = "index.html"
	}
	if strings.ContainsAny(f, "/\\") || strings.HasPrefix(f, ".") {
		http.NotFound(w, r)
		return
	}
	h.serveFile(w, r, f)
}

// serveFile serves one embedded file of web/.
func (h *Handler) serveFile(w http.ResponseWriter, r *http.Request, f string) {
	b, err := webFS.ReadFile("web/" + f)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	ct := "text/html; charset=utf-8"
	switch {
	case strings.HasSuffix(f, ".js"):
		ct = "text/javascript; charset=utf-8"
	case strings.HasSuffix(f, ".css"):
		ct = "text/css; charset=utf-8"
	}
	w.Header().Set("Content-Type", ct)
	_, _ = w.Write(b)
}

// SpaceInfo is a served space as the admin page shows it.
type SpaceInfo struct {
	Path     string `json:"path"`
	Dir      string `json:"dir"`
	Auth     string `json:"auth"`
	MaxUsers int    `json:"max_users"`
	// OK is false when the space cannot serve (Problem says why); a broken
	// space stays off the front page and the space list.
	OK      bool   `json:"ok"`
	Problem string `json:"problem,omitempty"`
	// Logic says why the space's logic is off (it serves without its game).
	Logic  string `json:"logic,omitempty"`
	MinApp string `json:"min_app,omitempty"`
	// From the space's manifest and folder (Spaces tab).
	Title     string `json:"title,omitempty"`
	Thumbnail string `json:"thumbnail,omitempty"`
	Hidden    bool   `json:"hidden,omitempty"`
	Bytes     int64  `json:"bytes"`
	Players   int    `json:"players"`
}

// Status is the body of GET /admin/api/status.
type Status struct {
	Version       string      `json:"version"`
	UptimeSeconds int64       `json:"uptime_seconds"`
	Spaces        []SpaceInfo `json:"spaces"`
	Rooms         int         `json:"rooms"`
	Users         int         `json:"users"`
	Ticks         uint64      `json:"ticks"`
	SnapshotBytes uint64      `json:"snapshot_bytes"`
	HeapBytes     uint64      `json:"heap_bytes"`
	Goroutines    int         `json:"goroutines"`
	OS            string      `json:"os"`
	OpenReports   int         `json:"open_reports"`
	PeakToday     int         `json:"peak_today"`
	// TickBudgetMs is one tick's share of time (1000 / tick rate).
	TickBudgetMs float64 `json:"tick_budget_ms"`
	// Health is what /healthz answers; omitted when not wired.
	Health *health.Answer `json:"health,omitempty"`
}

func (h *Handler) status(w http.ResponseWriter, r *http.Request) {
	var ms runtime.MemStats
	runtime.ReadMemStats(&ms)
	st := Status{
		Version:       h.cfg.Version,
		UptimeSeconds: int64(h.cfg.Now().Sub(h.started) / time.Second),
		Spaces:        []SpaceInfo{},
		HeapBytes:     ms.HeapAlloc,
		Goroutines:    runtime.NumGoroutine(),
		OS:            runtime.GOOS + "/" + runtime.GOARCH,
	}
	if h.cfg.Reports != nil {
		st.OpenReports = h.cfg.Reports.Open()
	}
	if h.cfg.Spaces != nil {
		for _, sp := range h.cfg.Spaces() {
			// No passwords or allowlists: the page never needs secrets.
			info := SpaceInfo{Path: sp.Path, Dir: sp.Dir, Auth: sp.Auth, MaxUsers: sp.MaxUsers, OK: true, Hidden: sp.Hidden}
			if h.cfg.Summary != nil {
				if sum, ok := h.cfg.Summary(sp.Path); ok {
					info.Title, info.Thumbnail, info.Bytes = sum.Title, sum.Thumbnail, sum.Bytes
				}
			}
			if h.cfg.Players != nil {
				info.Players = h.cfg.Players(sp.Path)
			}
			if h.cfg.Check != nil {
				c := h.cfg.Check(sp.Path)
				info.OK, info.Problem, info.Logic, info.MinApp = c.Problem == "", c.Problem, c.Logic, c.MinApp
			}
			st.Spaces = append(st.Spaces, info)
		}
	}
	for _, d := range h.cfg.Rooms.Details() {
		st.Rooms++
		st.Users += len(d.Users)
	}
	st.Ticks, st.SnapshotBytes = h.cfg.Rooms.Counters()
	st.PeakToday = max(h.cfg.Rooms.PeakToday(), st.Users)
	if h.cfg.TickRate > 0 {
		st.TickBudgetMs = 1000 / float64(h.cfg.TickRate)
	}
	if h.cfg.Health != nil {
		a := h.cfg.Health()
		st.Health = &a
	}
	writeJSON(w, st)
}

func (h *Handler) rooms(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, h.cfg.Rooms.Details())
}

func (h *Handler) bans(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, h.cfg.Rooms.Bans())
}

// KickRequest is the body of POST /admin/api/kick.
type KickRequest struct {
	Space    string `json:"space"`
	Instance uint16 `json:"instance"`
	ID       uint32 `json:"id"`
	// Name is who is kicked, for Recent actions; Reason is shown to them.
	Name   string `json:"name,omitempty"`
	Reason string `json:"reason,omitempty"`
}

// BanRequest is the body of POST /admin/api/ban and /unban. Minutes 0 bans
// with no end: it outlasts a restart when wsd has a [store], otherwise it
// ends when wsd restarts.
type BanRequest struct {
	Key     string `json:"key"`
	Minutes int    `json:"minutes"`
	Reason  string `json:"reason,omitempty"`
	// Address also bans the address the key last joined from, for as long:
	// a new key costs nothing, but everyone on that network is kept out.
	Address bool `json:"address,omitempty"`
	// Name is who is banned, for Recent actions.
	Name string `json:"name,omitempty"`
}

// MaxBanMinutes caps a run-time ban (30 days).
const MaxBanMinutes = 30 * 24 * 60

func (h *Handler) kick(w http.ResponseWriter, r *http.Request) {
	var q KickRequest
	if !readJSON(w, r, &q) {
		return
	}
	if q.Space == "" || q.Instance == 0 || q.ID == 0 {
		http.Error(w, "space, instance and id are required", http.StatusBadRequest)
		return
	}
	h.cfg.Rooms.KickWith(q.Space, q.Instance, q.ID, clip(q.Reason, MaxReason))
	h.cfg.Log.Info("admin: kick", "space", q.Space, "instance", q.Instance, "id", q.ID, "reason", q.Reason, "remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "kick", withReason(fmt.Sprintf("Kicked %s from %s #%d", nameOr(q.Name, fmt.Sprint("#", q.ID)), q.Space, q.Instance), q.Reason))
	writeJSON(w, map[string]bool{"ok": true})
}

// logic serves one room's logic: variables (private ones too), states,
// timers and the latest events, for the app's debug menu (M10.15).
// GET /admin/api/logic?space=/plaza&instance=1
func (h *Handler) logic(w http.ResponseWriter, r *http.Request) {
	space := r.URL.Query().Get("space")
	inst, err := strconv.ParseUint(r.URL.Query().Get("instance"), 10, 16)
	if space == "" || err != nil || inst == 0 {
		http.Error(w, "space and instance are required", http.StatusBadRequest)
		return
	}
	d, ok := h.cfg.Rooms.LogicDebug(space, uint16(inst))
	if !ok {
		http.Error(w, "no such room", http.StatusNotFound)
		return
	}
	writeJSON(w, d)
}

func (h *Handler) ban(w http.ResponseWriter, r *http.Request) {
	var q BanRequest
	if !readJSON(w, r, &q) {
		return
	}
	if !config.ValidKey(q.Key) {
		http.Error(w, "key is not a base64url Ed25519 public key", http.StatusBadRequest)
		return
	}
	if q.Minutes < 0 || q.Minutes > MaxBanMinutes {
		http.Error(w, "minutes must be 0 to 43200", http.StatusBadRequest)
		return
	}
	b, err := h.cfg.Rooms.Ban(q.Key, time.Duration(q.Minutes)*time.Minute, q.Address, q.Reason, "admin")
	if errors.Is(err, modstate.ErrFull) {
		http.Error(w, err.Error(), http.StatusInsufficientStorage)
		return
	}
	h.cfg.Log.Info("admin: ban", "key", q.Key, "minutes", q.Minutes, "address", b.Address, "reason", b.Reason,
		"remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "ban", withReason(fmt.Sprintf("Banned %s %s", nameOr(q.Name, audit.Short(q.Key)), forMinutes(q.Minutes)), b.Reason))
	writeJSON(w, changed(map[string]any{"ok": true, "address": b.Address, "ban": b}, err))
}

// changed adds "warning" to an answer when a change applies but was not
// saved (it ends when wsd restarts).
func changed(out map[string]any, err error) map[string]any {
	if err != nil {
		out["warning"] = err.Error()
	}
	return out
}

func (h *Handler) unban(w http.ResponseWriter, r *http.Request) {
	var q BanRequest
	if !readJSON(w, r, &q) {
		return
	}
	err := h.cfg.Rooms.Unban(q.Key)
	h.cfg.Log.Info("admin: unban", "key", q.Key, "remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "unban", "Lifted the ban on "+nameOr(q.Name, audit.Short(q.Key)))
	writeJSON(w, changed(map[string]any{"ok": true}, err))
}

func (h *Handler) reload(w http.ResponseWriter, r *http.Request) {
	if h.cfg.Reload == nil {
		http.Error(w, "reload is not available", http.StatusNotImplemented)
		return
	}
	changed, err := h.cfg.Reload()
	out := map[string]any{"changed": changed}
	if err != nil {
		out["error"] = err.Error()
	}
	h.cfg.Log.Info("admin: reload", "changed", changed, "err", err, "remote", r.RemoteAddr)
	if err == nil {
		h.cfg.Audit.Add("admin", "reload", "Reloaded wsd.toml")
	}
	writeJSON(w, out)
}

func readJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	return readJSONMax(w, r, v, 4<<10)
}

func readJSONMax(w http.ResponseWriter, r *http.Request, v any, limit int64) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		var mbe *http.MaxBytesError
		code := http.StatusBadRequest
		if errors.As(err, &mbe) {
			code = http.StatusRequestEntityTooLarge
		}
		http.Error(w, "bad request body: "+err.Error(), code)
		return false
	}
	return true
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(v)
}
