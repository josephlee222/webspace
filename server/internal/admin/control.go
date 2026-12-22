package admin

import (
	"fmt"
	"net/http"
	"strings"
	"unicode/utf8"

	"github.com/josephlee222/webspace/server/internal/httpjson"
)

// Room controls and the activity list of the tabbed admin page (0.4.0
// R-C): a server line to one room or one person, closing a room, the
// recent actions, and what Reload config would change.

// MaxReason bounds a kick or close reason, as a ban's.
const MaxReason = 200

// MessageRequest is POST /admin/api/message: a server line to one room
// (ID 0) or one person in it.
type MessageRequest struct {
	Space    string `json:"space"`
	Instance uint16 `json:"instance"`
	ID       uint32 `json:"id,omitempty"`
	Name     string `json:"name,omitempty"` // who, for Recent actions
	Text     string `json:"text"`
}

// CloseRequest is POST /admin/api/close.
type CloseRequest struct {
	Space    string `json:"space"`
	Instance uint16 `json:"instance"`
	Reason   string `json:"reason,omitempty"`
}

// RecentActions is how many actions GET /admin/api/actions lists.
const RecentActions = 50

func (h *Handler) registerControl() {
	h.mux.HandleFunc("POST "+Prefix+"/api/message", h.message)
	h.mux.HandleFunc("POST "+Prefix+"/api/close", h.closeRoom)
	h.mux.HandleFunc("GET "+Prefix+"/api/actions", h.actions)
	h.mux.HandleFunc("GET "+Prefix+"/api/reload/preview", h.reloadPreview)
}

func (h *Handler) message(w http.ResponseWriter, r *http.Request) {
	var q MessageRequest
	if !readJSON(w, r, &q) {
		return
	}
	q.Text = strings.TrimSpace(q.Text)
	if q.Space == "" || q.Instance == 0 || q.Text == "" || utf8.RuneCountInString(q.Text) > MaxBroadcastRunes {
		http.Error(w, "space, instance and text (1 to 500 characters) are required", http.StatusBadRequest)
		return
	}
	if !h.cfg.Rooms.Message(q.Space, q.Instance, q.ID, q.Text) {
		http.Error(w, "no such room", http.StatusNotFound)
		return
	}
	to := fmt.Sprintf("%s #%d", q.Space, q.Instance)
	if q.ID != 0 {
		to = nameOr(q.Name, fmt.Sprint("#", q.ID)) + " in " + to
	}
	h.cfg.Log.Info("admin: message", "space", q.Space, "instance", q.Instance, "id", q.ID, "remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "message", fmt.Sprintf("Messaged %s: %s", to, clip(q.Text, 80)))
	httpjson.Write(w, http.StatusOK, map[string]bool{"ok": true})
}

func (h *Handler) closeRoom(w http.ResponseWriter, r *http.Request) {
	var q CloseRequest
	if !readJSON(w, r, &q) {
		return
	}
	if q.Space == "" || q.Instance == 0 {
		http.Error(w, "space and instance are required", http.StatusBadRequest)
		return
	}
	q.Reason = clip(strings.TrimSpace(q.Reason), MaxReason)
	if !h.cfg.Rooms.CloseRoom(q.Space, q.Instance, q.Reason) {
		http.Error(w, "no such room", http.StatusNotFound)
		return
	}
	h.cfg.Log.Info("admin: close room", "space", q.Space, "instance", q.Instance, "reason", q.Reason, "remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "close", withReason(fmt.Sprintf("Closed %s #%d", q.Space, q.Instance), q.Reason))
	httpjson.Write(w, http.StatusOK, map[string]bool{"ok": true})
}

func (h *Handler) actions(w http.ResponseWriter, r *http.Request) {
	httpjson.Write(w, http.StatusOK, h.cfg.Audit.Recent(RecentActions))
}

// ReloadPreview is GET /admin/api/reload/preview: what Reload config would
// change ("changes" may be empty), or why wsd.toml can't be read.
type ReloadPreview struct {
	Changes []string `json:"changes"`
	Error   string   `json:"error,omitempty"`
	// Available is false when wsd runs without wsd.toml (nothing to reload).
	Available bool `json:"available"`
}

func (h *Handler) reloadPreview(w http.ResponseWriter, r *http.Request) {
	out := ReloadPreview{Changes: []string{}, Available: h.cfg.Reload != nil}
	if h.cfg.Preview != nil {
		changes, err := h.cfg.Preview()
		if err != nil {
			out.Error = err.Error()
		} else if changes != nil {
			out.Changes = changes
		}
	}
	httpjson.Write(w, http.StatusOK, out)
}

func clip(s string, n int) string {
	if utf8.RuneCountInString(s) <= n {
		return s
	}
	return string([]rune(s)[:n-1]) + "…"
}

func withReason(text, reason string) string {
	if reason = strings.TrimSpace(reason); reason != "" {
		return text + ": " + clip(reason, MaxReason)
	}
	return text
}

func nameOr(name, fallback string) string {
	if name = strings.TrimSpace(name); name != "" {
		return clip(name, 40)
	}
	return fallback
}

// forMinutes says a ban's length: "for 1 day", "for 15 min", "with no end".
func forMinutes(m int) string {
	switch {
	case m == 0:
		return "with no end"
	case m%(24*60) == 0:
		return plural(m/(24*60), "day")
	case m%60 == 0:
		return plural(m/60, "hour")
	}
	return fmt.Sprintf("for %d min", m)
}

func plural(n int, unit string) string {
	if n != 1 {
		unit += "s"
	}
	return fmt.Sprintf("for %d %s", n, unit)
}
