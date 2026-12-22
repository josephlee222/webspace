package admin

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/josephlee222/webspace/server/internal/audit"
	"github.com/josephlee222/webspace/server/internal/httpjson"
	"io"
	"net/http"
	"strconv"
	"strings"

	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/store"
)

// SavedData is the part of saved.Data the Saved data section uses (v0.3
// M14.12). Nil when wsd has no store.
type SavedData interface {
	Info() saved.Info
	Spaces() ([]saved.SpaceUsage, error)
	Players(space, q string) ([]saved.PlayerSummary, error)
	Values(space, key string) (map[string]json.RawMessage, error)
	Set(space, key, name string, raw json.RawMessage) error
	ResetPlayer(space, key string) error
	ResetSpace(space string) error
	Export(space string, w io.Writer) error
	Import(space string, r io.Reader, replace bool) (int, error)
	Backup(w io.Writer) error
	// Build canvases (0.4.0 M21.24): the Builds tab.
	Canvases(space string) ([]saved.CanvasInfo, error)
	CanvasCells(space, kind, name string) ([]byte, [3]int, error)
	ClearCanvas(space, kind, name string) error
}

// Body limits: one edited value can be a whole map (a player holds at most
// logic.MaxSavedPlayerBytes, the room 256 KB); an import is a whole space.
const (
	maxSetBody    = 512 << 10
	maxImportBody = 64 << 20
)

func (h *Handler) registerSaved() {
	h.mux.HandleFunc("GET "+Prefix+"/api/saved", h.savedSpaces)
	h.mux.HandleFunc("GET "+Prefix+"/api/saved/players", h.savedPlayers)
	h.mux.HandleFunc("GET "+Prefix+"/api/saved/values", h.savedValues)
	h.mux.HandleFunc("GET "+Prefix+"/api/saved/export", h.savedExport)
	h.mux.HandleFunc("GET "+Prefix+"/api/saved/backup", h.savedBackup)
	h.mux.HandleFunc("POST "+Prefix+"/api/saved/set", h.savedSet)
	h.mux.HandleFunc("POST "+Prefix+"/api/saved/reset", h.savedReset)
	h.mux.HandleFunc("POST "+Prefix+"/api/saved/import", h.savedImport)
}

// SavedOverview is GET /admin/api/saved.
type SavedOverview struct {
	On     bool               `json:"on"`
	Store  saved.Info         `json:"store"`
	Spaces []saved.SpaceUsage `json:"spaces"`
}

func (h *Handler) savedSpaces(w http.ResponseWriter, r *http.Request) {
	if h.cfg.Saved == nil {
		httpjson.Write(w, http.StatusOK, SavedOverview{Spaces: []saved.SpaceUsage{}})
		return
	}
	out := SavedOverview{On: true, Store: h.cfg.Saved.Info()}
	sp, err := h.cfg.Saved.Spaces()
	if err != nil {
		out.Store.Error = err.Error()
	}
	out.Spaces = sp
	if out.Spaces == nil {
		out.Spaces = []saved.SpaceUsage{}
	}
	httpjson.Write(w, http.StatusOK, out)
}

// savedOn answers 404 when wsd keeps no saved data.
func (h *Handler) savedOn(w http.ResponseWriter) bool {
	if h.cfg.Saved == nil {
		http.Error(w, "saved data is off (no [store] path)", http.StatusNotFound)
		return false
	}
	return true
}

// spaceParam reads ?space=, which must be a path.
func spaceParam(w http.ResponseWriter, r *http.Request) (string, bool) {
	sp := r.URL.Query().Get("space")
	if !strings.HasPrefix(sp, "/") || strings.ContainsRune(sp, 0) {
		http.Error(w, "space must be a path such as /farm", http.StatusBadRequest)
		return "", false
	}
	return sp, true
}

func (h *Handler) savedPlayers(w http.ResponseWriter, r *http.Request) {
	if !h.savedOn(w) {
		return
	}
	sp, ok := spaceParam(w, r)
	if !ok {
		return
	}
	list, err := h.cfg.Saved.Players(sp, r.URL.Query().Get("q"))
	if err != nil {
		savedError(w, err)
		return
	}
	httpjson.Write(w, http.StatusOK, list)
}

func (h *Handler) savedValues(w http.ResponseWriter, r *http.Request) {
	if !h.savedOn(w) {
		return
	}
	sp, ok := spaceParam(w, r)
	if !ok {
		return
	}
	vals, err := h.cfg.Saved.Values(sp, r.URL.Query().Get("key"))
	if err != nil {
		savedError(w, err)
		return
	}
	httpjson.Write(w, http.StatusOK, vals)
}

// SavedSetRequest is the body of POST /admin/api/saved/set. Key "" edits a
// room variable; otherwise the player with that key id.
type SavedSetRequest struct {
	Space string          `json:"space"`
	Key   string          `json:"key"`
	Name  string          `json:"name"`
	Value json.RawMessage `json:"value"`
}

func (h *Handler) savedSet(w http.ResponseWriter, r *http.Request) {
	if !h.savedOn(w) {
		return
	}
	var q SavedSetRequest
	if !readJSONMax(w, r, &q, maxSetBody) {
		return
	}
	if !strings.HasPrefix(q.Space, "/") || q.Name == "" || len(q.Value) == 0 {
		http.Error(w, "space, name and value are required", http.StatusBadRequest)
		return
	}
	if err := h.cfg.Saved.Set(q.Space, q.Key, q.Name, q.Value); err != nil {
		savedError(w, err)
		return
	}
	h.cfg.Log.Info("admin: saved value set", "space", q.Space, "key", q.Key, "name", q.Name, "remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "saved", fmt.Sprintf("Set %s in %s's saved data", q.Name, q.Space))
	httpjson.Write(w, http.StatusOK, map[string]bool{"ok": true})
}

// SavedResetRequest is the body of POST /admin/api/saved/reset: one player
// (Key) or, with Key "", everything the space saved.
type SavedResetRequest struct {
	Space string `json:"space"`
	Key   string `json:"key"`
}

func (h *Handler) savedReset(w http.ResponseWriter, r *http.Request) {
	if !h.savedOn(w) {
		return
	}
	var q SavedResetRequest
	if !readJSON(w, r, &q) {
		return
	}
	if !strings.HasPrefix(q.Space, "/") {
		http.Error(w, "space is required", http.StatusBadRequest)
		return
	}
	var err error
	if q.Key != "" {
		err = h.cfg.Saved.ResetPlayer(q.Space, q.Key)
	} else {
		err = h.cfg.Saved.ResetSpace(q.Space)
	}
	if err != nil {
		savedError(w, err)
		return
	}
	h.cfg.Log.Info("admin: saved data reset", "space", q.Space, "key", q.Key, "remote", r.RemoteAddr)
	if q.Key == "" {
		h.cfg.Audit.Add("admin", "saved", "Reset all saved data of "+q.Space)
	} else {
		h.cfg.Audit.Add("admin", "saved", fmt.Sprintf("Reset %s's saved data in %s", audit.Short(q.Key), q.Space))
	}
	httpjson.Write(w, http.StatusOK, map[string]bool{"ok": true})
}

// savedExport downloads ?space= as a webspace-saved/1 file.
func (h *Handler) savedExport(w http.ResponseWriter, r *http.Request) {
	if !h.savedOn(w) {
		return
	}
	sp, ok := spaceParam(w, r)
	if !ok {
		return
	}
	var buf bytes.Buffer
	if err := h.cfg.Saved.Export(sp, &buf); err != nil {
		savedError(w, err)
		return
	}
	name := "saved" + strings.ReplaceAll(sp, "/", "-") + "-" + h.cfg.Now().UTC().Format("20060102") + ".json"
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Content-Disposition", `attachment; filename="`+name+`"`)
	_, _ = w.Write(buf.Bytes())
}

// savedImport reads a webspace-saved/1 file into ?space= (&replace=1 drops
// what the space saved first). The space must have no open room.
func (h *Handler) savedImport(w http.ResponseWriter, r *http.Request) {
	if !h.savedOn(w) {
		return
	}
	sp, ok := spaceParam(w, r)
	if !ok {
		return
	}
	replace, _ := strconv.ParseBool(r.URL.Query().Get("replace"))
	n, err := h.cfg.Saved.Import(sp, http.MaxBytesReader(w, r.Body, maxImportBody), replace)
	if err != nil {
		var mbe *http.MaxBytesError
		if errors.As(err, &mbe) {
			http.Error(w, "import file is larger than 64 MB", http.StatusRequestEntityTooLarge)
			return
		}
		savedError(w, err)
		return
	}
	h.cfg.Log.Info("admin: saved data imported", "space", sp, "players", n, "replace", replace, "remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "saved", fmt.Sprintf("Imported saved data of %d players into %s", n, sp))
	httpjson.Write(w, http.StatusOK, map[string]any{"ok": true, "players": n})
}

// savedBackup downloads a copy of the whole store (a hot copy: rooms keep
// running). Buffered so a failure is an error status, not half a file.
func (h *Handler) savedBackup(w http.ResponseWriter, r *http.Request) {
	if !h.savedOn(w) {
		return
	}
	var buf bytes.Buffer
	if err := h.cfg.Saved.Backup(&buf); err != nil {
		savedError(w, err)
		return
	}
	h.cfg.Audit.Add("admin", "backup", "Downloaded a backup of the saved data")
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Disposition", `attachment; filename="`+saved.BackupName(h.cfg.Now())+`"`)
	w.Header().Set("Content-Length", strconv.Itoa(buf.Len()))
	_, _ = w.Write(buf.Bytes())
}

// savedError maps saved errors to statuses: in use 409, bad values and
// limits 400, nothing there 404, a closed or locked store 503.
func savedError(w http.ResponseWriter, err error) {
	code := http.StatusInternalServerError
	switch {
	case errors.Is(err, saved.ErrInUse):
		code = http.StatusConflict
	case errors.Is(err, saved.ErrBadValue), errors.Is(err, saved.ErrRoomFull), errors.Is(err, saved.ErrPlayerFull):
		code = http.StatusBadRequest
	case errors.Is(err, saved.ErrNothingSaved), errors.Is(err, saved.ErrNoPlayer):
		code = http.StatusNotFound
	case errors.Is(err, store.ErrClosed), errors.Is(err, store.ErrLocked):
		code = http.StatusServiceUnavailable
	}
	http.Error(w, err.Error(), code)
}
