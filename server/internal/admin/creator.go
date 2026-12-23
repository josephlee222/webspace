package admin

import (
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"net/http"

	"rsc.io/qr"

	"github.com/josephlee222/webspace/server/internal/audit"
	"github.com/josephlee222/webspace/server/internal/creator"
	"github.com/josephlee222/webspace/server/internal/httpjson"
)

// Creator spaces on the Spaces tab: every creator space with its revisions
// (Make live, Download source), Delete and Restore, Upload source (a zipped
// voxel space folder), who may remix it and the requests to, and the creators with their invites. The admin page
// acts as an owner.

var adminActor = creator.Actor{Admin: true}

// CreatorIDRequest names a creator space (and a revision).
type CreatorIDRequest struct {
	ID       string `json:"id"`
	Revision int    `json:"revision,omitempty"`
}

// InviteRequest is POST /admin/api/creator/invite.
type InviteRequest struct {
	Uses int `json:"uses"`
	Days int `json:"days"`
}

func (h *Handler) registerCreator() {
	h.mux.HandleFunc("GET "+Prefix+"/api/creator", h.creatorState)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/new", h.creatorNew)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/upload", h.creatorUpload)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/draft", h.creatorDraft)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/publish", h.creatorPublish)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/live", h.creatorLive)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/delete", h.creatorDelete)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/restore", h.creatorRestore)
	h.mux.HandleFunc("GET "+Prefix+"/api/creator/source", h.creatorSource)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/remix", h.creatorRemix)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/remix/answer", h.creatorRemixAnswer)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/invite", h.creatorInvite)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/invite/delete", h.creatorInviteDelete)
	h.mux.HandleFunc("POST "+Prefix+"/api/creator/revoke", h.creatorRevoke)
}

// creatorOn answers 404 when [creator] is off.
func (h *Handler) creatorOn(w http.ResponseWriter) *creator.Service {
	if h.cfg.Creator == nil {
		http.Error(w, "the creator API is off ([creator] enabled = true in wsd.toml)", http.StatusNotFound)
	}
	return h.cfg.Creator
}

func (h *Handler) creatorState(w http.ResponseWriter, _ *http.Request) {
	c := h.cfg.Creator
	if c == nil {
		httpjson.Write(w, http.StatusOK, map[string]any{"enabled": false})
		return
	}
	spaces := []creator.SpaceView{}
	for _, m := range c.Store().All() {
		spaces = append(spaces, c.View(adminActor, m))
	}
	creators, invites, err := c.List()
	if err != nil {
		h.creatorFail(w, err)
		return
	}
	st := c.Settings()
	settings := map[string]any{"prefix": st.Prefix, "spaces_per_creator": st.SpacesPerCreator, "source_mb": st.SourceMB,
		"revisions_kept": st.RevisionsKept, "builds_per_hour": st.BuildsPerHour}
	httpjson.Write(w, http.StatusOK, map[string]any{"enabled": true, "settings": settings, "spaces": spaces,
		"creators": creators, "invites": invites})
}

func (h *Handler) creatorNew(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q struct{ Path, Title string }
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	m, err := c.Create(adminActor, q.Path, q.Title)
	if err != nil {
		h.creatorFail(w, err)
		return
	}
	h.cfg.Audit.Add("admin", "creator", "Made the creator space "+m.Path)
	httpjson.Write(w, http.StatusOK, c.View(adminActor, m))
}

func (h *Handler) creatorUpload(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	if c == nil {
		return
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, int64(c.Settings().SourceMB+1)<<20))
	if err != nil {
		http.Error(w, "the zip is bigger than the source limit", http.StatusRequestEntityTooLarge)
		return
	}
	id := r.URL.Query().Get("id")
	src, err := c.PutZip(adminActor, id, body)
	if err != nil {
		h.creatorFail(w, err)
		return
	}
	h.cfg.Audit.Add("admin", "creator", fmt.Sprintf("Uploaded a source to %s (%d files)", h.creatorPath(id), len(src)))
	httpjson.Write(w, http.StatusOK, map[string]any{"files": len(src), "bytes": src.Bytes()})
}

func (h *Handler) creatorDraft(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q CreatorIDRequest
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	rep, err := c.BuildDraft(r.Context(), adminActor, q.ID)
	if err != nil {
		h.creatorFail(w, err)
		return
	}
	httpjson.Write(w, http.StatusOK, rep)
}

func (h *Handler) creatorPublish(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q CreatorIDRequest
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	m, err := c.Space(adminActor, q.ID)
	if err == nil {
		var rev *creator.Revision
		if rev, err = c.Publish(adminActor, q.ID, m.Live); err == nil {
			h.cfg.Audit.Add("admin", "creator", fmt.Sprintf("Published %s revision %d", m.Path, rev.N))
			httpjson.Write(w, http.StatusOK, rev)
			return
		}
	}
	h.creatorFail(w, err)
}

func (h *Handler) creatorLive(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q CreatorIDRequest
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	if err := c.Rollback(adminActor, q.ID, q.Revision); err != nil {
		h.creatorFail(w, err)
		return
	}
	h.cfg.Audit.Add("admin", "creator", fmt.Sprintf("Made revision %d of %s live", q.Revision, h.creatorPath(q.ID)))
	httpjson.Write(w, http.StatusOK, map[string]any{"ok": true})
}

func (h *Handler) creatorDelete(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q CreatorIDRequest
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	if err := c.Delete(adminActor, q.ID); err != nil {
		h.creatorFail(w, err)
		return
	}
	h.cfg.Audit.Add("admin", "creator", "Deleted the creator space "+h.creatorPath(q.ID)+" (restorable for 7 days)")
	httpjson.Write(w, http.StatusOK, map[string]any{"ok": true})
}

func (h *Handler) creatorRestore(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q CreatorIDRequest
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	if err := c.Restore(adminActor, q.ID); err != nil {
		h.creatorFail(w, err)
		return
	}
	h.cfg.Audit.Add("admin", "creator", "Restored the creator space "+h.creatorPath(q.ID))
	httpjson.Write(w, http.StatusOK, map[string]any{"ok": true})
}

func (h *Handler) creatorSource(w http.ResponseWriter, r *http.Request) {
	if c := h.creatorOn(w); c != nil {
		c.ServeSource(w, r, adminActor, r.URL.Query().Get("id"), r.URL.Query().Get("revision"))
	}
}

// creatorRemix sets who may remix a space; its maker's name stays.
func (h *Handler) creatorRemix(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q struct{ ID, Who string }
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	if err := c.SetRemix(adminActor, q.ID, q.Who, c.Store().Remix(q.ID).Name); err != nil {
		h.creatorFail(w, err)
		return
	}
	h.cfg.Audit.Add("admin", "creator", fmt.Sprintf("Set who may remix %s to %s", h.creatorPath(q.ID), q.Who))
	httpjson.Write(w, http.StatusOK, map[string]any{"ok": true})
}

func (h *Handler) creatorRemixAnswer(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q struct {
		ID, Key, Name string
		Allow         bool
	}
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	if err := c.AnswerRemix(adminActor, q.ID, q.Key, q.Allow); err != nil {
		h.creatorFail(w, err)
		return
	}
	did := "Did not let"
	if q.Allow {
		did = "Let"
	}
	h.cfg.Audit.Add("admin", "creator", fmt.Sprintf("%s %s remix %s", did, nameOr(q.Name, audit.Short(q.Key)), h.creatorPath(q.ID)))
	httpjson.Write(w, http.StatusOK, map[string]any{"ok": true})
}

func (h *Handler) creatorInvite(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q InviteRequest
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	inv, code, err := c.MakeInvite("admin page", q.Uses, q.Days)
	if err != nil {
		h.creatorFail(w, err)
		return
	}
	link := creator.InviteLink(r.Host, code)
	out := map[string]any{"invite": inv, "link": link}
	if png, err := qrPNG(link); err == nil {
		out["qr"] = png
	}
	h.cfg.Audit.Add("admin", "creator", fmt.Sprintf("Made a creator invite (%s, %d days)", usesText(q.Uses), q.Days))
	httpjson.Write(w, http.StatusOK, out)
}

// qrPNG draws text as a QR code, a data: URL the page shows as an image
// (the page's policy allows data: images, nothing from elsewhere).
func qrPNG(text string) (string, error) {
	code, err := qr.Encode(text, qr.M)
	if err != nil {
		return "", err
	}
	code.Scale = 6
	return "data:image/png;base64," + base64.StdEncoding.EncodeToString(code.PNG()), nil
}

func usesText(n int) string {
	switch n {
	case 0:
		return "any number of uses"
	case 1:
		return "one use"
	}
	return fmt.Sprint(n, " uses")
}

func (h *Handler) creatorInviteDelete(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q struct{ ID string }
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	if err := c.DeleteInvite(q.ID); err != nil {
		h.creatorFail(w, err)
		return
	}
	h.cfg.Audit.Add("admin", "creator", "Deleted a creator invite")
	httpjson.Write(w, http.StatusOK, map[string]any{"ok": true})
}

func (h *Handler) creatorRevoke(w http.ResponseWriter, r *http.Request) {
	c := h.creatorOn(w)
	var q struct{ Key, Name string }
	if c == nil || !readJSON(w, r, &q) {
		return
	}
	n, err := c.Revoke(q.Key)
	if err != nil {
		h.creatorFail(w, err)
		return
	}
	h.cfg.Audit.Add("admin", "creator", fmt.Sprintf("Took the creator role from %s (%d spaces offline)",
		nameOr(q.Name, audit.Short(q.Key)), n))
	httpjson.Write(w, http.StatusOK, map[string]any{"spaces": n})
}

// creatorFail answers a creator refusal as plain text. A refusal is 400,
// not the API's 403: the page reads a 403 as signed out.
func (h *Handler) creatorFail(w http.ResponseWriter, err error) {
	var e *creator.Error
	if !errors.As(err, &e) {
		h.cfg.Log.Error("admin creator", "err", err)
		http.Error(w, "something went wrong on the server", http.StatusInternalServerError)
		return
	}
	status := http.StatusBadRequest
	switch {
	case errors.Is(e, creator.ErrNotFound):
		status = http.StatusNotFound
	case errors.Is(e, creator.ErrConflict):
		status = http.StatusConflict
	case errors.Is(e, creator.ErrBusy):
		status = http.StatusServiceUnavailable
	case errors.Is(e, creator.ErrLimit):
		status = http.StatusTooManyRequests
	}
	http.Error(w, e.Msg, status)
}

func (h *Handler) creatorPath(id string) string {
	if m, err := h.cfg.Creator.Store().Meta(id); err == nil {
		return m.Path
	}
	return id
}
