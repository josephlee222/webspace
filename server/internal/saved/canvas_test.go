package saved

import (
	"errors"
	"math/rand/v2"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/store"
)

const canvasPub = `{"format": "webspace-logic/1", "interactables": {"desk": {"at": [0,0,0]}},
  "canvases": {
    "wall": {"at": [0,0,0], "size": [4,4,4], "voxel": 0.25, "palette": ["#ff0000", "#00ff00"], "builders": "everyone"},
    "free": {"at": [2,0,0], "size": [4,4,4], "voxel": 0.25, "palette": ["#ff0000", "#00ff00"], "builders": "everyone"}}}`

const canvasRules = `{"format": "webspace-rules/1", "saved": ["wall"], "rules": [
  {"when": "interact", "target": "desk", "do": [
    {"canvas_store": "free", "slot": "'room'"},
    {"canvas_store": "free", "slot": "'mine:' + player.key", "player": true}]}]}`

func canvasProgram(t *testing.T, rules string) *logic.Program {
	t.Helper()
	p, problems := logic.LoadBytes([]byte(canvasPub), []byte(rules), nil)
	if len(problems) > 0 {
		t.Fatal(strings.Join(problems, "\n"))
	}
	return p
}

func build(t *testing.T, e *logic.Engine, id uint32, canvas string, list ...int) {
	t.Helper()
	var ed []logic.Edit
	for i := 0; i < len(list); i += 2 {
		ed = append(ed, logic.Edit{Index: uint16(list[i]), Colour: uint8(list[i+1])})
	}
	if err := e.Build(id, canvas, 1, logic.EncodeEdits(ed)); err != nil {
		t.Fatal(err)
	}
}

func cellsOf(t *testing.T, e *logic.Engine, canvas string) []byte {
	t.Helper()
	cs := e.Full(0).Canvases[canvas]
	cells, err := logic.DecodeCells(cs.Cells, 64)
	if err != nil {
		t.Fatal(err)
	}
	return cells
}

func TestSavedCanvasSurvivesAndShares(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(1_000_000, 0)}
	p := canvasProgram(t, canvasRules)
	if !p.HasSaved() {
		t.Fatal("a saved canvas needs the store")
	}
	r := newReg(st, c)
	a, b := open(t, r, p), open(t, r, p)
	a.e.Join(1, "keyA", "Ann")
	a.e.Move(1, [3]float64{0, 0, 0})
	build(t, a.e, 1, "wall", 0, 1, 5, 2)
	build(t, a.e, 1, "free", 3, 1)
	a.e.Tick(50 * time.Millisecond) // canvas.changed, then saves
	b.e.TakeChanges()
	b.e.Tick(50 * time.Millisecond)
	ch := b.e.TakeChanges()
	if ch == nil || ch.Canvases["wall"].Cells == nil {
		t.Fatalf("b did not get the saved wall: %+v", ch)
	}
	if got := cellsOf(t, b.e, "wall"); got[0] != 1 || got[5] != 2 {
		t.Fatalf("b's wall %v", got[:8])
	}
	if got := cellsOf(t, b.e, "free"); got[3] != 0 {
		t.Error("free is not saved, so b keeps its own")
	}
	// Slots: one for the room, one filed under Ann.
	if err := a.e.Interact(1, "desk", -1); err != nil {
		t.Fatal(err)
	}
	if errs := a.e.TakeErrors(); len(errs) > 0 {
		t.Fatal(errs)
	}
	a.link.Close()
	b.link.Close()
	if err := r.Close(); err != nil {
		t.Fatal(err)
	}

	r = newReg(st, c)
	rm := open(t, r, p)
	if got := cellsOf(t, rm.e, "wall"); got[0] != 1 || got[5] != 2 {
		t.Fatalf("after restart %v", got[:8])
	}
	sl, ok := rm.link.Slot("mine:" + logic.KeyID("keyA"))
	if !ok || sl.Owner != logic.KeyID("keyA") || sl.Size != [3]int{4, 4, 4} || sl.SavedAt == 0 {
		t.Fatalf("player slot %+v %v", sl, ok)
	}
	if cells, _ := logic.DecodeCells(sl.Cells, 64); cells[3] != 1 {
		t.Errorf("slot cells %v", cells[:4])
	}
	info, err := r.Data().Canvases("/farm")
	if err != nil || len(info) != 3 || info[0].Name != "wall" || info[0].Count != 2 || info[1].Kind != "slot" ||
		info[1].Owner != logic.KeyID("keyA") || info[2].Name != "room" {
		t.Fatalf("list %+v %v", info, err)
	}
	if err := rm.link.DropSlot("room"); err != nil {
		t.Fatal(err)
	}
	if _, ok := rm.link.Slot("room"); ok {
		t.Error("dropped slot still reads")
	}
	if err := r.Data().ClearCanvas("/farm", "canvas", "wall"); err != ErrInUse {
		t.Errorf("clearing an open space: %v", err)
	}
	rm.link.Close()
	if err := r.Close(); err != nil {
		t.Fatal(err)
	}
	if raw, _ := st.Get(slotKey("/farm", "room")); raw != nil {
		t.Error("dropped slot still stored")
	}
	d := NewData(st)
	if err := d.ClearCanvas("/farm", "canvas", "wall"); err != nil {
		t.Fatal(err)
	}
	if raw, _ := st.Get(canvasKey("/farm", "wall")); raw != nil {
		t.Error("cleared canvas still stored")
	}
	if err := d.ResetSpace("/farm"); err != nil {
		t.Fatal(err)
	}
	if raw, _ := st.Get(slotKey("/farm", "mine:"+logic.KeyID("keyA"))); raw != nil {
		t.Error("reset left a slot")
	}
}

func TestSlotLimits(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(1_000_000, 0)}
	r := newReg(st, c)
	rm := open(t, r, canvasProgram(t, canvasRules))
	defer r.Close()
	for i := range logic.MaxPlayerSlots {
		if err := rm.link.SetSlot("p"+itoa(i), logic.SavedSlot{Size: [3]int{1, 1, 1}, Cells: []byte{0, 1}, Owner: "k"}); err != nil {
			t.Fatal(err)
		}
	}
	if err := rm.link.SetSlot("extra", logic.SavedSlot{Size: [3]int{1, 1, 1}, Cells: []byte{0, 1}, Owner: "k"}); err != ErrPlayerSlots {
		t.Errorf("slot %d: %v", logic.MaxPlayerSlots+1, err)
	}
	// Storing over one of the player's own slots is fine.
	if err := rm.link.SetSlot("p0", logic.SavedSlot{Size: [3]int{1, 1, 1}, Cells: []byte{0, 2}, Owner: "k"}); err != nil {
		t.Errorf("overwrite: %v", err)
	}
	if err := rm.link.DropSlot("p1"); err != nil {
		t.Fatal(err)
	}
	if err := rm.link.SetSlot("extra", logic.SavedSlot{Size: [3]int{1, 1, 1}, Cells: []byte{0, 1}, Owner: "k"}); err != nil {
		t.Errorf("after a drop: %v", err)
	}
	big := make([]byte, 0, 2*contract.MaxCanvasCells)
	rng := rand.New(rand.NewPCG(1, 2))
	for range contract.MaxCanvasCells {
		big = append(big, 0, byte(rng.IntN(256))) // noise does not deflate
	}
	if err := rm.link.SetSlot("big", logic.SavedSlot{Size: [3]int{32, 32, 32}, Cells: big}); err != ErrSlotTooBig {
		t.Errorf("big slot: %v", err)
	}
}

func TestSlotRecord(t *testing.T) {
	s := logic.SavedSlot{Size: [3]int{3, 2, 1}, Cells: []byte{5, 1}, Owner: "abc", SavedAt: -5}
	back, err := decodeSlot(encodeSlot(s))
	if err != nil || back.Size != s.Size || back.Owner != "abc" || back.SavedAt != -5 || string(back.Cells) != string(s.Cells) {
		t.Fatalf("%+v %v", back, err)
	}
	for _, bad := range [][]byte{nil, {2}, {1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 9}} {
		if _, err := decodeSlot(bad); err == nil {
			t.Errorf("% x read", bad)
		}
	}
}

// The admin page deletes a slot while its space is open (through the hub,
// so no room writes it back) and refuses a live saved canvas (0.4.0 M21.24).
func TestClearBuildsWhileOpen(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(1_000_000, 0)}
	r := newReg(st, c)
	defer r.Close()
	rm := open(t, r, canvasProgram(t, canvasRules))
	if err := rm.link.SetSlot("room", logic.SavedSlot{Size: [3]int{1, 1, 1}, Cells: []byte{0, 1}, Owner: "k"}); err != nil {
		t.Fatal(err)
	}
	d := r.Data()
	if list, err := d.Canvases("/farm"); err != nil || len(list) != 1 || list[0].Name != "room" {
		t.Fatalf("listed %v %v", list, err)
	}
	if err := d.ClearCanvas("/farm", "slot", "room"); err != nil {
		t.Fatal(err)
	}
	if _, ok := rm.link.Slot("room"); ok {
		t.Error("the room still has the slot")
	}
	if list, _ := d.Canvases("/farm"); len(list) != 0 {
		t.Errorf("still stored: %v", list)
	}
	if err := d.ClearCanvas("/farm", "slot", "room"); !errors.Is(err, ErrNoBuild) {
		t.Errorf("gone slot: %v", err)
	}
	if err := d.ClearCanvas("/farm", "canvas", "wall"); !errors.Is(err, ErrInUse) {
		t.Errorf("a live saved canvas: %v", err)
	}
}
