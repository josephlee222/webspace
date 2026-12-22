package admin

import (
	"errors"
	"fmt"
	"net/http"
	"strings"

	"github.com/josephlee222/webspace/server/internal/httpjson"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/room"
	"github.com/josephlee222/webspace/server/internal/saved"
)

// The Builds tab (0.4.0 M21.24): the build canvases of open rooms and the
// saved canvases and slots of every space, drawn in the browser from their
// cells; a moderator clears a live canvas or deletes a saved build.

// BuildRooms is the part of room.Manager the Builds tab uses; nil: no
// live canvases.
type BuildRooms interface {
	Canvases() []room.RoomCanvases
	ClearCanvas(space string, instance uint16, canvas string) error
}

// BuildsOverview is GET /admin/api/builds: the live canvases, which the
// tab polls, and with ?saved=1 the saved builds (a store scan, so only
// when the tab opens or after a change).
type BuildsOverview struct {
	Live []room.RoomCanvases `json:"live"`
	// Saved is on when wsd keeps saved data; Spaces are the spaces with
	// canvases (their logic names some) or saved builds.
	Saved  bool         `json:"saved"`
	Spaces []BuildSpace `json:"spaces,omitempty"`
}

// BuildSpace is one space's canvases and saved builds.
type BuildSpace struct {
	Space    string             `json:"space"`
	Canvases []string           `json:"canvases"` // the canvases its logic names
	Items    []saved.CanvasInfo `json:"items"`    // saved canvases and slots
	Error    string             `json:"error,omitempty"`
}

// BuildCells is GET /admin/api/builds/cells: a saved build to draw.
type BuildCells struct {
	Size [3]int `json:"size"`
	// Cells are run-length (logic.EncodeCells), base64 in JSON.
	Cells   []byte   `json:"cells"`
	Colours []string `json:"colours"`
}

// BuildClearRequest is POST /admin/api/builds/clear: empty a live canvas.
type BuildClearRequest struct {
	Space    string `json:"space"`
	Instance uint16 `json:"instance"`
	Canvas   string `json:"canvas"`
}

// BuildDeleteRequest is POST /admin/api/builds/delete: delete a saved
// canvas (its space closed) or slot.
type BuildDeleteRequest struct {
	Space string `json:"space"`
	Kind  string `json:"kind"` // "canvas" or "slot"
	Name  string `json:"name"`
}

func (h *Handler) registerBuilds() {
	h.mux.HandleFunc("GET "+Prefix+"/api/builds", h.builds)
	h.mux.HandleFunc("GET "+Prefix+"/api/builds/cells", h.buildCells)
	h.mux.HandleFunc("POST "+Prefix+"/api/builds/clear", h.buildClear)
	h.mux.HandleFunc("POST "+Prefix+"/api/builds/delete", h.buildDelete)
}

// program is a space's logic, or nil.
func (h *Handler) program(space string) *logic.Program {
	if h.cfg.Logic == nil {
		return nil
	}
	p, problems := h.cfg.Logic(space)
	if len(problems) > 0 {
		return nil
	}
	return p
}

func (h *Handler) builds(w http.ResponseWriter, r *http.Request) {
	out := BuildsOverview{Live: []room.RoomCanvases{}, Saved: h.cfg.Saved != nil}
	if h.cfg.Builds != nil {
		out.Live = h.cfg.Builds.Canvases()
	}
	if r.URL.Query().Get("saved") == "1" && h.cfg.Spaces != nil {
		out.Spaces = []BuildSpace{}
		for _, sp := range h.cfg.Spaces() {
			bs := BuildSpace{Space: sp.Path, Canvases: []string{}, Items: []saved.CanvasInfo{}}
			if p := h.program(sp.Path); p != nil {
				bs.Canvases = p.CanvasNames()
			}
			if h.cfg.Saved != nil {
				items, err := h.cfg.Saved.Canvases(sp.Path)
				if err != nil {
					bs.Error = err.Error()
				} else if items != nil {
					bs.Items = items
				}
			}
			if len(bs.Canvases) > 0 || len(bs.Items) > 0 || bs.Error != "" {
				out.Spaces = append(out.Spaces, bs)
			}
		}
	}
	httpjson.Write(w, http.StatusOK, out)
}

// buildKind reads kind, "canvas" or "slot".
func buildKind(w http.ResponseWriter, kind string) bool {
	if kind != "canvas" && kind != "slot" {
		http.Error(w, `kind must be "canvas" or "slot"`, http.StatusBadRequest)
		return false
	}
	return true
}

func (h *Handler) buildCells(w http.ResponseWriter, r *http.Request) {
	if !h.savedOn(w) {
		return
	}
	sp, ok := spaceParam(w, r)
	if !ok {
		return
	}
	q := r.URL.Query()
	kind, name := q.Get("kind"), q.Get("name")
	if !buildKind(w, kind) {
		return
	}
	cells, size, err := h.cfg.Saved.CanvasCells(sp, kind, name)
	if err != nil {
		buildError(w, err)
		return
	}
	httpjson.Write(w, http.StatusOK, BuildCells{Size: size, Cells: logic.EncodeCells(cells), Colours: h.buildColours(sp, kind, name, size)})
}

// buildColours is a saved build's palette: its canvas's for a saved
// canvas; for a slot (any canvas may have stored it) the first canvas of
// the same size, else the first canvas. Nil: the page draws a grey ramp.
func (h *Handler) buildColours(space, kind, name string, size [3]int) []string {
	p := h.program(space)
	if p == nil {
		return nil
	}
	if kind == "canvas" {
		return p.Colours(name)
	}
	names := p.CanvasNames()
	for _, n := range names {
		if p.Public.Canvases[n].Size == size {
			return p.Colours(n)
		}
	}
	if len(names) > 0 {
		return p.Colours(names[0])
	}
	return nil
}

func (h *Handler) buildClear(w http.ResponseWriter, r *http.Request) {
	var q BuildClearRequest
	if !readJSON(w, r, &q) {
		return
	}
	if q.Space == "" || q.Instance == 0 || q.Canvas == "" {
		http.Error(w, "space, instance and canvas are required", http.StatusBadRequest)
		return
	}
	if h.cfg.Builds == nil {
		http.Error(w, "no such room", http.StatusNotFound)
		return
	}
	if err := h.cfg.Builds.ClearCanvas(q.Space, q.Instance, q.Canvas); err != nil {
		code := http.StatusBadRequest
		if errors.Is(err, room.ErrNoRoom) {
			code = http.StatusNotFound
		}
		http.Error(w, err.Error(), code)
		return
	}
	h.cfg.Log.Info("admin: clear canvas", "space", q.Space, "instance", q.Instance, "canvas", q.Canvas,
		"remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "build", fmt.Sprintf("Cleared canvas %s in %s #%d", q.Canvas, q.Space, q.Instance))
	httpjson.Write(w, http.StatusOK, map[string]bool{"ok": true})
}

func (h *Handler) buildDelete(w http.ResponseWriter, r *http.Request) {
	if !h.savedOn(w) {
		return
	}
	var q BuildDeleteRequest
	if !readJSON(w, r, &q) {
		return
	}
	if !strings.HasPrefix(q.Space, "/") || q.Name == "" {
		http.Error(w, "space and name are required", http.StatusBadRequest)
		return
	}
	if !buildKind(w, q.Kind) {
		return
	}
	if err := h.cfg.Saved.ClearCanvas(q.Space, q.Kind, q.Name); err != nil {
		buildError(w, err)
		return
	}
	h.cfg.Log.Info("admin: delete build", "space", q.Space, "kind", q.Kind, "name", q.Name, "remote", r.RemoteAddr)
	h.cfg.Audit.Add("admin", "build", fmt.Sprintf("Deleted saved %s %s of %s", q.Kind, clip(q.Name, 60), q.Space))
	httpjson.Write(w, http.StatusOK, map[string]bool{"ok": true})
}

func buildError(w http.ResponseWriter, err error) {
	if errors.Is(err, saved.ErrNoBuild) {
		http.Error(w, err.Error(), http.StatusNotFound)
		return
	}
	if errors.Is(err, saved.ErrInUse) {
		http.Error(w, "the space is open: clear the canvas in its room instead (it is live)", http.StatusConflict)
		return
	}
	savedError(w, err)
}
