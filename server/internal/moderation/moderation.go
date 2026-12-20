// Package moderation is what people and moderators do about each other in
// rooms (v0.3 M15-C): roles from wsd.toml, mute and remove, and reports.
//
//	GET  /api/roles      {"owner": [keys], "moderator": [keys]}, public
//	POST /api/moderate   {"action": "kick"|"mute"|"unmute", "key": target}
//	POST /api/report     {"key": target, "reason": "...", "note": "..."}
//
// The two POSTs need Authorization: Bearer <room session token>; the token's
// key is the one acting, in the room of the token's space where it is
// seated. Reports keep the room's last chat lines and are listed on the
// admin page (Reports).
package moderation

import (
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/josephlee222/webspace/server/internal/audit"
	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/ratelimit"
	"github.com/josephlee222/webspace/server/internal/room"
	"github.com/josephlee222/webspace/server/internal/textclean"
)

// Paths.
const (
	RolesPath    = "/api/roles"
	ModeratePath = "/api/moderate"
	ReportPath   = "/api/report"
)

// Limits.
const (
	MaxBody      = 4 << 10
	MaxNoteRunes = 500
	// ModeratePerMinute bounds moderator actions per key.
	ModeratePerMinute = 30
)

// Reasons a report can give; the app offers these.
var Reasons = []string{"spam", "harassment", "inappropriate", "cheating", "other"}

// Error codes in {"error": code, "message": text} answers.
const (
	CodeBadRequest   = "bad_request"
	CodeUnauthorized = "unauthorized"
	CodeForbidden    = "forbidden"
	CodeNotFound     = "not_found"
	CodeRateLimited  = "rate_limited"
	CodeOff          = "reports_off"
)

// Verifier checks room session tokens (auth.Service).
type Verifier interface {
	VerifyWithGrace(token string, grace time.Duration) (auth.Claims, error)
}

// TokenGrace is how long past its hour a room token still works here: the
// caller must also be seated in a room of the token's space right now
// (Moderate and ReportContext check), so a long stay still can report.
const TokenGrace = 24 * time.Hour

// Rooms is the room side (room.Manager).
type Rooms interface {
	Moderate(space, actor, target, action string) error
	ReportContext(space, reporter, target string) (room.ReportContext, error)
}

// Config wires a Handler.
type Config struct {
	Log   *slog.Logger
	Auth  Verifier
	Rooms Rooms
	// Roles lists the keys with a role (site.Site.Roles), read per request
	// so wsd.toml reloads apply.
	Roles func() (owners, moderators []string)
	// Reports keeps reports; nil turns POST /api/report off.
	Reports *Reports
	PerHour int // reports per reporter key
	// Audit records in-app kicks and mutes for the admin page; nil: none.
	Audit *audit.Log
}

// Handler serves the three routes.
type Handler struct {
	cfg      Config
	reports  *ratelimit.Buckets
	moderate *ratelimit.Buckets
}

// New creates a Handler.
func New(c Config) *Handler {
	if c.PerHour <= 0 {
		c.PerHour = config.DefaultReportsPerHour
	}
	return &Handler{cfg: c, reports: ratelimit.NewBucketsPerHour(c.PerHour, c.PerHour),
		moderate: ratelimit.NewBuckets(ModeratePerMinute, ModeratePerMinute)}
}

// Register adds the routes to mux.
func (h *Handler) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET "+RolesPath, h.roles)
	mux.HandleFunc("POST "+ModeratePath, h.moderateHandler)
	mux.HandleFunc("POST "+ReportPath, h.report)
}

func (h *Handler) roles(w http.ResponseWriter, _ *http.Request) {
	owners, mods := h.cfg.Roles()
	w.Header().Set("Cache-Control", "no-cache")
	writeJSON(w, http.StatusOK, map[string][]string{"owner": owners, "moderator": mods})
}

// claims checks the Bearer room token.
func (h *Handler) claims(w http.ResponseWriter, r *http.Request) (auth.Claims, bool) {
	token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	c, err := h.cfg.Auth.VerifyWithGrace(strings.TrimSpace(token), TokenGrace)
	if !ok || err != nil || c.Host != r.Host {
		fail(w, http.StatusUnauthorized, CodeUnauthorized, "a room session token is needed")
		return auth.Claims{}, false
	}
	return c, true
}

func readBody(w http.ResponseWriter, r *http.Request, v any) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, MaxBody))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		fail(w, http.StatusBadRequest, CodeBadRequest, "body must be a small JSON object")
		return false
	}
	return true
}

func (h *Handler) moderateHandler(w http.ResponseWriter, r *http.Request) {
	c, ok := h.claims(w, r)
	if !ok {
		return
	}
	var req struct {
		Action string `json:"action"`
		Key    string `json:"key"`
	}
	if !readBody(w, r, &req) {
		return
	}
	if !config.ValidKey(req.Key) {
		fail(w, http.StatusBadRequest, CodeBadRequest, "key must be a base64url Ed25519 public key")
		return
	}
	if ok, _ := h.moderate.Allow(c.Key); !ok {
		fail(w, http.StatusTooManyRequests, CodeRateLimited, "too many actions; wait a moment")
		return
	}
	err := h.cfg.Rooms.Moderate(c.Space, c.Key, req.Key, req.Action)
	switch {
	case err == nil:
		h.cfg.Audit.Add("moderator "+audit.Short(c.Key), req.Action,
			fmt.Sprintf("%s %s in %s (in the app)", pastTense(req.Action), audit.Short(req.Key), c.Space))
		writeJSON(w, http.StatusOK, map[string]string{"action": req.Action, "key": req.Key})
	case errors.Is(err, room.ErrBadAction):
		fail(w, http.StatusBadRequest, CodeBadRequest, "action must be kick, mute or unmute")
	case errors.Is(err, room.ErrNotAllowed):
		fail(w, http.StatusForbidden, CodeForbidden, "your role can't do that to them")
	default:
		fail(w, http.StatusNotFound, CodeNotFound, "they are not in your room")
	}
}

func pastTense(action string) string {
	switch action {
	case "kick":
		return "Kicked"
	case "mute":
		return "Muted"
	case "unmute":
		return "Unmuted"
	}
	return action
}

func (h *Handler) report(w http.ResponseWriter, r *http.Request) {
	if h.cfg.Reports == nil {
		fail(w, http.StatusNotFound, CodeOff, "this server does not take reports")
		return
	}
	c, ok := h.claims(w, r)
	if !ok {
		return
	}
	var req struct {
		Key    string `json:"key"`
		Reason string `json:"reason"`
		Note   string `json:"note"`
	}
	if !readBody(w, r, &req) {
		return
	}
	if !config.ValidKey(req.Key) || req.Key == c.Key {
		fail(w, http.StatusBadRequest, CodeBadRequest, "key must be someone else's public key")
		return
	}
	if !validReason(req.Reason) {
		fail(w, http.StatusBadRequest, CodeBadRequest, "reason must be one of "+strings.Join(Reasons, ", "))
		return
	}
	if !utf8.ValidString(req.Note) || utf8.RuneCountInString(req.Note) > MaxNoteRunes {
		fail(w, http.StatusBadRequest, CodeBadRequest, "note must be at most 500 characters")
		return
	}
	if ok, wait := h.reports.Allow(c.Key); !ok {
		w.Header().Set("Retry-After", retryAfter(wait))
		fail(w, http.StatusTooManyRequests, CodeRateLimited, "too many reports; try again later")
		return
	}
	ctx, err := h.cfg.Rooms.ReportContext(c.Space, c.Key, req.Key)
	if err != nil {
		fail(w, http.StatusNotFound, CodeNotFound, "you are not in a room of this space")
		return
	}
	rep := h.cfg.Reports.Add(Report{
		Space: c.Space, Instance: ctx.Instance, Reporter: c.Key, Target: req.Key, TargetName: ctx.TargetName,
		Reason: req.Reason, Note: strings.TrimSpace(textclean.Clean(req.Note, true)), Chat: ctx.Chat,
	})
	h.cfg.Log.Info("report", "id", rep.ID, "space", c.Space, "reason", req.Reason)
	writeJSON(w, http.StatusOK, map[string]string{"id": rep.ID})
}

func validReason(r string) bool {
	for _, x := range Reasons {
		if r == x {
			return true
		}
	}
	return false
}

func retryAfter(d time.Duration) string { return strconv.Itoa(int(d.Seconds()) + 1) }

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func fail(w http.ResponseWriter, status int, code, msg string) {
	writeJSON(w, status, map[string]string{"error": code, "message": msg})
}
