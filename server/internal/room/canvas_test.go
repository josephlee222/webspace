package room

import (
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

func canvasLogic(t *testing.T) Options {
	t.Helper()
	pub := `{"format": "webspace-logic/1", "interactables": {"desk": {"at": [0, 0, 0]}},
	  "canvases": {
	    "bench": {"at": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.25, "palette": ["#ff0000", "#00ff00"], "builders": "everyone"},
	    "mine": {"at": [2, 0, 0], "size": [2, 2, 2], "voxel": 0.25, "palette": ["#ffffff"]}}}`
	rules := `{"format": "webspace-rules/1", "rules": [{"when": "interact", "target": "desk", "do": [
	  {"canvas_allow": "mine", "who": "[player.id]"}, {"canvas_owner": "mine", "who": "player.id"},
	  {"canvas_label": "mine", "text": "{{player.name}}'s"}]}]}`
	p, problems := logic.LoadBytes([]byte(pub), []byte(rules), nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	return Options{Logic: func(string) (*logic.Program, []string) { return p, nil }}
}

func canvasNamed(st protogo.LogicState, name string) (protogo.LogicCanvas, bool) {
	for _, c := range st.Canvases {
		if c.Name == name {
			return c, true
		}
	}
	return protogo.LogicCanvas{}, false
}

func build(r *Room, f *fake, seq uint32, edits ...logic.Edit) {
	r.Logic(f.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindBuild, Target: "bench", Seq: seq,
		Edits: logic.EncodeEdits(edits)})
}

func (f *fake) nextEdits() []protogo.LogicCanvasBatch {
	f.t.Helper()
	b, ok := protogo.ReadLogicCanvasEdits(f.next(wsproto.MessageLogicCanvasEdits))
	if !ok {
		f.t.Fatal("bad LogicCanvasEdits")
	}
	return b
}

// Canvases go to version 5 apps: all of them on joining, edits every tick
// to everyone, and who may build worked out for each app. Version 4 apps
// see the space without them.
func TestCanvasesOverTheWire(t *testing.T) {
	m := newManager(t, canvasLogic(t))
	a, b, old := newLogicFake(t, "a"), newLogicFake(t, "b"), newLogicFake(t, "old")
	a.Protocol, b.Protocol, old.Protocol = CanvasProtocol, CanvasProtocol, PortalProtocol
	r, _ := join(t, m, plaza, a)
	full := a.nextState(func(protogo.LogicState) bool { return true })
	bench, ok := canvasNamed(full, "bench")
	mine, _ := canvasNamed(full, "mine")
	if !full.Full || !ok || !bench.HasCells || !bench.CanBuild || bench.Size != [3]uint8{4, 4, 4} ||
		mine.CanBuild || !mine.HasCells {
		t.Fatalf("full canvases %+v", full.Canvases)
	}
	join(t, m, plaza, b)
	b.nextState(func(protogo.LogicState) bool { return true })
	join(t, m, plaza, old)
	if st := old.nextState(func(protogo.LogicState) bool { return true }); len(st.Canvases) != 0 {
		t.Fatalf("a version 4 app got canvases %+v", st.Canvases)
	}

	moveTo(r, a, 1, [3]float64{0.5, 0, 0.5})
	build(r, a, 7, logic.Edit{Index: 0, Colour: 1}, logic.Edit{Index: 5, Colour: 2})
	got := a.nextEdits()
	if len(got) != 1 || got[0].Seq != 7 || got[0].Rev != 1 || len(got[0].Edits) != 6 || got[0].Canvas != "bench" {
		t.Fatalf("a's echo %+v", got)
	}
	if bb := b.nextEdits(); len(bb) != 1 || bb[0].By != got[0].By || string(bb[0].Edits) != string(got[0].Edits) {
		t.Fatalf("b's batch %+v", bb)
	}

	// Pressing the desk gives a the small canvas: only a's frame says so.
	r.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "desk"})
	sa := a.nextState(func(s protogo.LogicState) bool { return len(s.Canvases) > 0 })
	sb := b.nextState(func(s protogo.LogicState) bool { return len(s.Canvases) > 0 })
	ma, _ := canvasNamed(sa, "mine")
	mb, _ := canvasNamed(sb, "mine")
	if !ma.CanBuild || !ma.Mine || ma.HasCells || ma.Label != "name-a's" || mb.CanBuild || mb.Mine || mb.Label != "name-a's" {
		t.Fatalf("mine for a %+v, for b %+v", ma, mb)
	}

	// A version 4 app never hears of canvases.
	for _, env := range old.frames(100 * time.Millisecond) {
		if env.MessageType() == wsproto.MessageLogicCanvasEdits {
			t.Fatal("a version 4 app got canvas edits")
		}
		if st, ok := protogo.ReadLogicState(env); ok && len(st.Canvases) > 0 {
			t.Fatal("a version 4 app got canvases")
		}
	}

	// b is out of range: refused, rolled back with an empty echo, and told why.
	build(r, b, 3, logic.Edit{Index: 1, Colour: 1})
	if code, msg, ok := protogo.ReadError(b.next(wsproto.MessageError)); !ok || code != wsproto.ErrorCodeNotAllowed || msg != "too far away" {
		t.Fatalf("error %v %q", code, msg)
	}
	if bb := b.nextEdits(); len(bb) != 1 || bb[0].Seq != 3 || len(bb[0].Edits) != 0 {
		t.Fatalf("refusal echo %+v", bb)
	}

	// The space is updated: version 5 apps hear why, older ones that the
	// room closed.
	if n := m.SpaceUpdated(plaza.Path); n != 1 {
		t.Fatalf("closed %d rooms", n)
	}
	if reason, _, _ := protogo.ReadKick(a.next(wsproto.MessageKick)); reason != wsproto.KickReasonSpaceUpdated {
		t.Errorf("a kicked with %v", reason)
	}
	if reason, _, _ := protogo.ReadKick(old.next(wsproto.MessageKick)); reason != wsproto.KickReasonRoomClosed {
		t.Errorf("old kicked with %v", reason)
	}
}

// Building fast is no attack: past the budget edits are refused (and
// rolled back) without strikes, so nobody is kicked.
func TestBuildFloodIsRefusedNotKicked(t *testing.T) {
	m := newManager(t, canvasLogic(t))
	a := newLogicFake(t, "a")
	a.Protocol = CanvasProtocol
	r, _ := join(t, m, plaza, a)
	moveTo(r, a, 1, [3]float64{0.5, 0, 0.5})
	const n = EditBurst + 40
	for i := range n {
		// Every edit changes a cell: 64 cells, the colour flips each round.
		build(r, a, uint32(i+1), logic.Edit{Index: uint16(i % 64), Colour: uint8(1 + (i/64)%2)})
	}
	applied, last := 0, uint32(0)
	for last < n {
		for _, b := range a.nextEdits() {
			applied += len(b.Edits) / contract.BuildEditBytes
			last = b.Seq
		}
	}
	// Refused edits are left out of the echo, which still answers the
	// last seq: the app rolls them back.
	if applied < EditBurst-1 || applied >= n {
		t.Errorf("applied %d of %d edits", applied, n)
	}
	for _, env := range a.frames(50 * time.Millisecond) {
		if env.MessageType() == wsproto.MessageKick {
			t.Fatal("kicked for building fast")
		}
	}
}

// The admin page lists open rooms' canvases with their owner's name, and
// a Clear empties one for everyone there (0.4.0 M21.24).
func TestAdminCanvases(t *testing.T) {
	m := newManager(t, canvasLogic(t))
	a := newLogicFake(t, "a")
	a.Protocol = CanvasProtocol
	r, _ := join(t, m, plaza, a)
	a.nextState(func(protogo.LogicState) bool { return true })
	moveTo(r, a, 1, [3]float64{0, 0, 0})
	build(r, a, 1, logic.Edit{Index: 0, Colour: 2}, logic.Edit{Index: 1, Colour: 1})
	a.nextEdits()
	r.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "desk"})
	time.Sleep(100 * time.Millisecond)

	list := m.Canvases()
	if len(list) != 1 || list[0].Space != plaza.Path || len(list[0].Canvases) != 2 {
		t.Fatalf("canvases %+v", list)
	}
	bench, mine := list[0].Canvases[0], list[0].Canvases[1]
	if bench.Name != "bench" || bench.Count != 2 || !bench.Everyone || len(bench.Colours) != 2 {
		t.Errorf("bench %+v", bench)
	}
	if mine.Owner != logic.KeyID(a.Key) || mine.OwnerName != a.Name || mine.Label != a.Name+"'s" {
		t.Errorf("mine %+v", mine)
	}

	if err := m.ClearCanvas(plaza.Path, 1, "bench"); err != nil {
		t.Fatal(err)
	}
	st := a.nextState(func(s protogo.LogicState) bool { c, ok := canvasNamed(s, "bench"); return ok && c.HasCells })
	if c, _ := canvasNamed(st, "bench"); len(c.Cells) == 0 {
		t.Fatal("no cells")
	} else if cells, _ := logic.DecodeCells(c.Cells, 64); cells[0] != 0 || cells[1] != 0 {
		t.Errorf("not cleared: %v", cells[:4])
	}
	if err := m.ClearCanvas(plaza.Path, 1, "gone"); err == nil {
		t.Error("an unknown canvas")
	}
	if err := m.ClearCanvas(plaza.Path, 9, "bench"); err != ErrNoRoom {
		t.Errorf("an unknown room: %v", err)
	}
}

// An edit batch with nothing applied (refused, or nothing to change) goes
// to its builder alone; one with edits goes to everyone.
func TestEmptyEchoGoesToItsBuilderOnly(t *testing.T) {
	m := newManager(t, canvasLogic(t))
	a, b := newLogicFake(t, "a"), newLogicFake(t, "b")
	a.Protocol, b.Protocol = CanvasProtocol, CanvasProtocol
	r, _ := join(t, m, plaza, a)
	join(t, m, plaza, b)
	moveTo(r, a, 1, [3]float64{0, 0, 0})
	time.Sleep(50 * time.Millisecond)
	build(r, a, 1, logic.Edit{Index: 5, Colour: 0}) // erasing an empty cell changes nothing
	if got := a.nextEdits(); len(got) != 1 || got[0].Seq != 1 || len(got[0].Edits) != 0 {
		t.Fatalf("echo to the builder %+v", got)
	}
	for _, env := range b.frames(200 * time.Millisecond) {
		if env.MessageType() == wsproto.MessageLogicCanvasEdits {
			t.Fatal("the other app got an empty batch")
		}
	}
	build(r, a, 2, logic.Edit{Index: 5, Colour: 1})
	if got := b.nextEdits(); len(got) != 1 || got[0].By != a.id || len(got[0].Edits) != 3 {
		t.Fatalf("edits to everyone %+v", got)
	}
}
