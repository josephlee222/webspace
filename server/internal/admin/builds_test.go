package admin

import (
	"bytes"
	"compress/flate"
	"encoding/base64"
	"encoding/json"
	"strings"
	"sync"
	"testing"

	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/room"
	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/store"
)

type fakeBuilds struct {
	mu      sync.Mutex
	cleared []string
}

func (f *fakeBuilds) Canvases() []room.RoomCanvases {
	return []room.RoomCanvases{{Space: "/yard", Instance: 1, Canvases: []room.CanvasDetail{{
		AdminCanvas: logic.AdminCanvas{Name: "bench", Size: [3]int{2, 2, 2}, Voxel: 0.25, Colours: []string{"#ff0000"},
			Rev: 3, Count: 1, Everyone: true, Owner: "abcdefghijkl", Cells: logic.EncodeCells([]byte{1, 0, 0, 0, 0, 0, 0, 0})},
		OwnerName: "Ana"}}}}
}

func (f *fakeBuilds) ClearCanvas(space string, instance uint16, canvas string) error {
	if space != "/yard" || instance != 1 {
		return room.ErrNoRoom
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	f.cleared = append(f.cleared, canvas)
	return nil
}

const yardLogic = `{"format": "webspace-logic/1", "palettes": {"wood": ["#aa7733", "#335577"]}, "canvases": {
  "bench": {"at": [0,0,0], "size": [2,2,2], "voxel": 0.25, "palette": "wood"},
  "big": {"at": [5,0,0], "size": [4,4,4], "voxel": 0.25, "palette": ["#ffffff"]}}}`

func newBuildsTest(t *testing.T) (*Handler, *fakeBuilds, store.Store) {
	t.Helper()
	st := store.NewMemory()
	cells := []byte{2, 0, 0, 0, 0, 0, 0, 1}
	slot := []byte{1, 2, 2, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0} // record v1, size 2x2x2, saved at 0, no owner
	slot = append(slot, deflateForTest(logic.EncodeCells(cells))...)
	err := st.Batch([]store.Op{
		store.Put(saved.CanvasPrefix("/yard")+"bench", deflateForTest(logic.PackCanvas([3]int{2, 2, 2}, cells))),
		store.Put(saved.SlotPrefix("/yard")+"hut:k1", slot),
	})
	if err != nil {
		t.Fatal(err)
	}
	p, problems := logic.LoadBytes([]byte(yardLogic), nil, nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	b := &fakeBuilds{}
	h := New(Config{Version: "test", Rooms: &fakeRooms{}, Saved: saved.NewData(st), Builds: b,
		Spaces: func() []config.Space { return []config.Space{{Path: "/plaza"}, {Path: "/yard"}} },
		Logic: func(space string) (*logic.Program, []string) {
			if space == "/yard" {
				return p, nil
			}
			return nil, nil
		}})
	return h, b, st
}

func TestBuildsTab(t *testing.T) {
	h, b, _ := newBuildsTest(t)
	var ov BuildsOverview
	w := do(h, "GET", "/admin/api/builds", local, "", nil)
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &ov) != nil {
		t.Fatalf("builds: %d %s", w.Code, w.Body)
	}
	if len(ov.Live) != 1 || ov.Live[0].Canvases[0].OwnerName != "Ana" || ov.Spaces != nil || !ov.Saved {
		t.Fatalf("live only without ?saved=1: %s", w.Body)
	}
	if !strings.Contains(w.Body.String(), `"cells":"`+base64.StdEncoding.EncodeToString(logic.EncodeCells([]byte{1, 0, 0, 0, 0, 0, 0, 0}))+`"`) {
		t.Errorf("cells are run-length in base64: %s", w.Body)
	}
	w = do(h, "GET", "/admin/api/builds?saved=1", local, "", nil)
	ov = BuildsOverview{}
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &ov) != nil || len(ov.Spaces) != 1 {
		t.Fatalf("saved: %d %s", w.Code, w.Body)
	}
	ys := ov.Spaces[0]
	if ys.Space != "/yard" || strings.Join(ys.Canvases, ",") != "bench,big" || len(ys.Items) != 2 ||
		ys.Items[0].Kind != "canvas" || ys.Items[0].Count != 2 || ys.Items[1].Name != "hut:k1" {
		t.Fatalf("yard: %+v", ys)
	}

	// Cells of a saved canvas come with its palette; a slot takes the
	// palette of the first canvas of its size.
	for _, q := range []string{"kind=canvas&name=bench", "kind=slot&name=hut:k1"} {
		var bc BuildCells
		w = do(h, "GET", "/admin/api/builds/cells?space=/yard&"+q, local, "", nil)
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &bc) != nil {
			t.Fatalf("%s: %d %s", q, w.Code, w.Body)
		}
		cells, _ := logic.DecodeCells(bc.Cells, 8)
		if bc.Size != [3]int{2, 2, 2} || cells[0] != 2 || cells[7] != 1 || strings.Join(bc.Colours, ",") != "#aa7733,#335577" {
			t.Errorf("%s: %+v %v", q, bc, cells)
		}
	}
	for q, code := range map[string]int{"kind=slot&name=gone": 404, "kind=thing&name=x": 400, "kind=canvas": 404} {
		if w := do(h, "GET", "/admin/api/builds/cells?space=/yard&"+q, local, "", nil); w.Code != code {
			t.Errorf("%s: %d, want %d", q, w.Code, code)
		}
	}

	if w := post(h, "builds/clear", `{"space":"/yard","instance":1,"canvas":"bench"}`); w.Code != 200 {
		t.Fatalf("clear: %d %s", w.Code, w.Body)
	}
	if w := post(h, "builds/clear", `{"space":"/yard","instance":2,"canvas":"bench"}`); w.Code != 404 {
		t.Errorf("clear in a closed room: %d", w.Code)
	}
	if w := post(h, "builds/clear", `{"space":"/yard","canvas":"bench"}`); w.Code != 400 {
		t.Errorf("clear without an instance: %d", w.Code)
	}
	if len(b.cleared) != 1 {
		t.Errorf("cleared %v", b.cleared)
	}

	if w := post(h, "builds/delete", `{"space":"/yard","kind":"slot","name":"hut:k1"}`); w.Code != 200 {
		t.Fatalf("delete: %d %s", w.Code, w.Body)
	}
	if w := post(h, "builds/delete", `{"space":"/yard","kind":"slot","name":"hut:k1"}`); w.Code != 404 {
		t.Errorf("delete again: %d", w.Code)
	}
	if w := do(h, "GET", "/admin/api/actions", local, "", nil); !strings.Contains(w.Body.String(), "Cleared canvas bench in /yard #1") ||
		!strings.Contains(w.Body.String(), "Deleted saved slot hut:k1 of /yard") {
		t.Errorf("recent actions: %s", w.Body)
	}
}

func deflateForTest(b []byte) []byte {
	var out bytes.Buffer
	w, _ := flate.NewWriter(&out, flate.BestSpeed)
	_, _ = w.Write(b)
	_ = w.Close()
	return out.Bytes()
}
