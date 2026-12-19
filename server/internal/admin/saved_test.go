package admin

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/store"
)

const farmExport = `{"format":"webspace-saved/1","space":"/farm","room":{"season":"spring"},
 "players":{"abc123":{"name":"Ann","seen":1700000000,"vars":{"coins":50,"plots":[1,2]}}}}`

func newSavedTest(t *testing.T) *Handler {
	t.Helper()
	d := saved.NewData(store.NewMemory())
	if _, err := d.Import("/farm", strings.NewReader(farmExport), false); err != nil {
		t.Fatal(err)
	}
	f := &fakeRooms{}
	return New(Config{Version: "test", Rooms: f, Saved: d})
}

func post(h *Handler, path, body string) *httptest.ResponseRecorder {
	return do(h, "POST", "/admin/api/"+path, local, body, map[string]string{CSRFHeader: "1"})
}

func TestSavedOverviewAndEdits(t *testing.T) {
	h := newSavedTest(t)
	w := do(h, "GET", "/admin/api/saved", local, "", nil)
	var ov SavedOverview
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &ov) != nil {
		t.Fatalf("overview: %d %s", w.Code, w.Body)
	}
	if !ov.On || len(ov.Spaces) != 1 || ov.Spaces[0].Space != "/farm" || ov.Spaces[0].Players != 1 || ov.Spaces[0].Room != 1 {
		t.Fatalf("overview: %+v", ov)
	}

	w = do(h, "GET", "/admin/api/saved/players?space=/farm&q=an", local, "", nil)
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"abc123"`) {
		t.Fatalf("players: %d %s", w.Code, w.Body)
	}
	w = do(h, "GET", "/admin/api/saved/values?space=/farm&key=abc123", local, "", nil)
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"coins":50`) {
		t.Fatalf("values: %d %s", w.Code, w.Body)
	}
	if w := do(h, "GET", "/admin/api/saved/values?space=/farm&key=nobody", local, "", nil); w.Code != 404 {
		t.Fatalf("unknown player: %d %s", w.Code, w.Body)
	}
	if w := do(h, "GET", "/admin/api/saved/values?space=farm", local, "", nil); w.Code != 400 {
		t.Fatalf("space without a slash: %d", w.Code)
	}

	if w := post(h, "saved/set", `{"space":"/farm","key":"abc123","name":"coins","value":75}`); w.Code != 200 {
		t.Fatalf("set: %d %s", w.Code, w.Body)
	}
	if w := post(h, "saved/set", `{"space":"/farm","key":"abc123","name":"coins","value":"lots"}`); w.Code != 400 {
		t.Fatalf("set of another kind: %d %s", w.Code, w.Body)
	}
	if w := post(h, "saved/set", `{"space":"/farm","name":"season","value":"summer"}`); w.Code != 200 {
		t.Fatalf("set room: %d %s", w.Code, w.Body)
	}
	w = do(h, "GET", "/admin/api/saved/export?space=/farm", local, "", nil)
	if w.Code != 200 || !strings.Contains(w.Header().Get("Content-Disposition"), "saved-farm-") ||
		!strings.Contains(w.Body.String(), `"coins": 75`) || !strings.Contains(w.Body.String(), `"summer"`) {
		t.Fatalf("export: %d %v %s", w.Code, w.Header(), w.Body)
	}
	exported := w.Body.String()

	if w := post(h, "saved/reset", `{"space":"/farm","key":"abc123"}`); w.Code != 200 {
		t.Fatalf("reset player: %d %s", w.Code, w.Body)
	}
	if w := do(h, "GET", "/admin/api/saved/values?space=/farm&key=abc123", local, "", nil); w.Code != 404 {
		t.Fatalf("player after reset: %d", w.Code)
	}
	if w := post(h, "saved/import?space=/farm2", exported); w.Code != 200 || !strings.Contains(w.Body.String(), `"players":1`) {
		t.Fatalf("import: %d %s", w.Code, w.Body)
	}
	if w := post(h, "saved/import?space=/farm2", `{"format":"other/9"}`); w.Code != 400 {
		t.Fatalf("bad import: %d %s", w.Code, w.Body)
	}
	if w := post(h, "saved/reset", `{"space":"/farm"}`); w.Code != 200 {
		t.Fatalf("reset space: %d %s", w.Code, w.Body)
	}
	w = do(h, "GET", "/admin/api/saved", local, "", nil)
	if !strings.Contains(w.Body.String(), `"/farm2"`) || strings.Contains(w.Body.String(), `"/farm"`) {
		t.Fatalf("after reset and import: %s", w.Body)
	}
	w = do(h, "GET", "/admin/api/saved/backup", local, "", nil)
	if w.Code != 200 || w.Body.Len() == 0 || !strings.HasPrefix(w.Header().Get("Content-Disposition"), "attachment") {
		t.Fatalf("backup: %d %v", w.Code, w.Header())
	}
}

func TestSavedNeedsHeaderAndStore(t *testing.T) {
	h := newSavedTest(t)
	if w := do(h, "POST", "/admin/api/saved/reset", local, `{"space":"/farm"}`, nil); w.Code != 403 {
		t.Fatalf("post without header: %d", w.Code)
	}
	if w := do(h, "GET", "/admin/api/saved/export?space=/farm", remote, "", nil); w.Code != 403 {
		t.Fatalf("remote export: %d", w.Code)
	}
	off, _ := newTest(t, "")
	w := do(off, "GET", "/admin/api/saved", local, "", nil)
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"on":false`) {
		t.Fatalf("off overview: %d %s", w.Code, w.Body)
	}
	if w := do(off, "GET", "/admin/api/saved/players?space=/farm", local, "", nil); w.Code != 404 {
		t.Fatalf("off players: %d", w.Code)
	}
}

func TestSavedErrorCodes(t *testing.T) {
	for err, want := range map[error]int{
		saved.ErrInUse:                         409,
		fmt.Errorf("x: %w", saved.ErrBadValue): 400,
		saved.ErrRoomFull:                      400,
		saved.ErrNothingSaved:                  404,
		store.ErrLocked:                        503,
		errors.New("disk on fire"):             500,
	} {
		w := httptest.NewRecorder()
		savedError(w, err)
		if w.Code != want {
			t.Errorf("%v: %d, want %d", err, w.Code, want)
		}
	}
}
