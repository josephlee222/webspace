package admin

import (
	"errors"
	"fmt"
	"github.com/josephlee222/webspace/server/internal/audit"
	"github.com/josephlee222/webspace/server/internal/httpjson"
	"net/http"
	"sort"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/modstate"
)

// RoleEntry is one key with a role, from wsd.toml or granted here.
type RoleEntry struct {
	Key    string    `json:"key"`
	Role   string    `json:"role"`
	Source string    `json:"source"` // "wsd.toml" or "granted"
	By     string    `json:"by,omitempty"`
	At     time.Time `json:"at,omitzero"`
}

// RoleRequest is POST /admin/api/role: Role "" takes a granted role back.
// wsd.toml roles change only in wsd.toml.
type RoleRequest struct {
	Key  string `json:"key"`
	Role string `json:"role"`
	Name string `json:"name,omitempty"` // who, for Recent actions
}

// MuteRequest is POST /admin/api/mute and /unmute. Minutes 0 mutes with
// no end; the default in the app is room.MuteFor.
type MuteRequest struct {
	Space   string `json:"space"`
	Key     string `json:"key"`
	Minutes int    `json:"minutes,omitempty"`
	Name    string `json:"name,omitempty"` // who, for Recent actions
}

// MaxMuteMinutes caps a mute set here (30 days), like bans.
const MaxMuteMinutes = MaxBanMinutes

func (h *Handler) registerPeople() {
	h.mux.HandleFunc("GET "+Prefix+"/api/roles", h.roleList)
	h.mux.HandleFunc("POST "+Prefix+"/api/role", h.roleSet)
	h.mux.HandleFunc("GET "+Prefix+"/api/mutes", h.muteList)
	h.mux.HandleFunc("POST "+Prefix+"/api/mute", h.mute)
	h.mux.HandleFunc("POST "+Prefix+"/api/unmute", h.unmute)
}

func (h *Handler) roleList(w http.ResponseWriter, _ *http.Request) {
	out := []RoleEntry{}
	if h.cfg.Roles != nil {
		owners, mods := h.cfg.Roles()
		for _, k := range owners {
			out = append(out, RoleEntry{Key: k, Role: modstate.RoleOwner, Source: "wsd.toml"})
		}
		for _, k := range mods {
			out = append(out, RoleEntry{Key: k, Role: modstate.RoleModerator, Source: "wsd.toml"})
		}
	}
	if h.cfg.Mod != nil {
		for _, g := range h.cfg.Mod.Grants() {
			out = append(out, RoleEntry{Key: g.Key, Role: g.Role, Source: "granted", By: g.By, At: g.At})
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Key < out[j].Key })
	httpjson.Write(w, http.StatusOK, out)
}

// modOn answers 501 when there is no moderation state to change.
func (h *Handler) modOn(w http.ResponseWriter) bool {
	if h.cfg.Mod == nil {
		http.Error(w, "roles and mutes are not available", http.StatusNotImplemented)
		return false
	}
	return true
}

func (h *Handler) roleSet(w http.ResponseWriter, r *http.Request) {
	var q RoleRequest
	if !readJSON(w, r, &q) || !h.modOn(w) {
		return
	}
	if !config.ValidKey(q.Key) {
		http.Error(w, "key is not a base64url Ed25519 public key", http.StatusBadRequest)
		return
	}
	var err error
	if q.Role == "" {
		_, err = h.cfg.Mod.Revoke(q.Key)
	} else {
		err = h.cfg.Mod.Grant(modstate.Grant{Key: q.Key, Role: q.Role, By: "admin"})
	}
	if errors.Is(err, modstate.ErrBadRole) {
		http.Error(w, "role must be moderator, owner or empty", http.StatusBadRequest)
		return
	}
	if errors.Is(err, modstate.ErrFull) {
		http.Error(w, err.Error(), http.StatusInsufficientStorage)
		return
	}
	h.cfg.Log.Info("admin: role", "key", q.Key, "role", q.Role, "remote", r.RemoteAddr)
	if q.Role == "" {
		h.cfg.Audit.Add("admin", "role", "Took the granted role from "+nameOr(q.Name, audit.Short(q.Key)))
	} else {
		h.cfg.Audit.Add("admin", "role", fmt.Sprintf("Made %s %s", nameOr(q.Name, audit.Short(q.Key)), q.Role))
	}
	httpjson.Write(w, http.StatusOK, changed(map[string]any{"ok": true}, err))
}

func (h *Handler) muteList(w http.ResponseWriter, _ *http.Request) {
	if h.cfg.Mod == nil {
		httpjson.Write(w, http.StatusOK, []modstate.Mute{})
		return
	}
	httpjson.Write(w, http.StatusOK, h.cfg.Mod.Mutes())
}

func (h *Handler) muteRequest(w http.ResponseWriter, r *http.Request) (MuteRequest, bool) {
	var q MuteRequest
	if !readJSON(w, r, &q) || !h.modOn(w) {
		return q, false
	}
	if q.Space == "" || !config.ValidKey(q.Key) {
		http.Error(w, "space and a base64url Ed25519 key are required", http.StatusBadRequest)
		return q, false
	}
	if q.Minutes < 0 || q.Minutes > MaxMuteMinutes {
		http.Error(w, "minutes must be 0 to 43200", http.StatusBadRequest)
		return q, false
	}
	return q, true
}

func (h *Handler) mute(w http.ResponseWriter, r *http.Request) {
	q, ok := h.muteRequest(w, r)
	if !ok {
		return
	}
	m := modstate.Mute{Space: q.Space, Key: q.Key, By: "admin", At: h.cfg.Now()}
	if q.Minutes > 0 {
		m.Until = m.At.Add(time.Duration(q.Minutes) * time.Minute)
	}
	err := h.cfg.Mod.Mute(m)
	if errors.Is(err, modstate.ErrFull) {
		http.Error(w, err.Error(), http.StatusInsufficientStorage)
		return
	}
	h.cfg.Log.Info("admin: mute", "space", q.Space, "key", q.Key, "minutes", q.Minutes, "remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "mute", fmt.Sprintf("Muted %s in %s", nameOr(q.Name, audit.Short(q.Key)), q.Space))
	httpjson.Write(w, http.StatusOK, changed(map[string]any{"ok": true}, err))
}

func (h *Handler) unmute(w http.ResponseWriter, r *http.Request) {
	q, ok := h.muteRequest(w, r)
	if !ok {
		return
	}
	_, err := h.cfg.Mod.Unmute(q.Space, q.Key)
	h.cfg.Log.Info("admin: unmute", "space", q.Space, "key", q.Key, "remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "unmute", fmt.Sprintf("Unmuted %s in %s", nameOr(q.Name, audit.Short(q.Key)), q.Space))
	httpjson.Write(w, http.StatusOK, changed(map[string]any{"ok": true}, err))
}
