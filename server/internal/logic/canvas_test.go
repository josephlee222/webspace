package logic

import (
	"bytes"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/voxfile"
)

const canvasPublic = `{"format": "webspace-logic/1",
  "interactables": {"desk": {"at": [0, 0, 0]}},
  "palettes": {"basic": ["#ff0000", "#00ff00", "#0000ff"]},
  "canvases": {
    "bench": {"at": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.25, "palette": "basic", "builders": "everyone",
              "prompt": "Build"},
    "small": {"at": [5, 0, 0], "size": [2, 2, 2], "voxel": 0.25, "palette": ["#ffffff"], "yaw": 90,
              "initial": "blueprints/one.vox"}}}`

// towerVox is a column of three colour-2 cubes, one cube on the ground in
// front: file axes are x, y, z up; canvas axes are x, y up, z.
func towerVox() []byte {
	w := &voxfile.World{Size: [3]int{1, 2, 3}, Cells: make([]uint8, 6)}
	for z := range 3 {
		w.Cells[0+1*(0+2*z)] = 2 // file (0, 0, z): canvas (0, z, 1)
	}
	w.Cells[0+1*(1+2*0)] = 1 // file (0, 1, 0): canvas (0, 0, 0)
	return voxfile.Write(w)
}

func oneVox() []byte {
	return voxfile.Write(&voxfile.World{Size: [3]int{1, 1, 1}, Cells: []uint8{1}})
}

func canvasFiles() map[string][]byte {
	return map[string][]byte{"blueprints/tower.vox": towerVox(), "blueprints/one.vox": oneVox()}
}

func canvasEngine(t *testing.T, rules string) *Engine {
	t.Helper()
	p, problems := LoadBytes([]byte(canvasPublic), []byte(rulesJSON(rules)), canvasFiles())
	if len(problems) > 0 {
		t.Fatal(strings.Join(problems, "\n"))
	}
	e := NewEngine(p, Options{Seed: 1, Wall: func() time.Time { return time.Unix(1_800_000_000, 0) }})
	e.Start(0)
	return e
}

func edits(list ...int) []byte {
	var out []Edit
	for i := 0; i < len(list); i += 2 {
		out = append(out, Edit{Index: uint16(list[i]), Colour: uint8(list[i+1])})
	}
	return EncodeEdits(out)
}

func TestCanvasEncoding(t *testing.T) {
	cells := make([]byte, 300)
	cells[0], cells[1], cells[299] = 3, 3, 9
	rle := EncodeCells(cells)
	if !bytes.Equal(rle, []byte{1, 3, 255, 0, 40, 0, 0, 9}) {
		t.Fatalf("rle % x", rle)
	}
	back, err := DecodeCells(rle, 300)
	if err != nil || !bytes.Equal(back, cells) {
		t.Fatalf("round trip: %v", err)
	}
	if _, err := DecodeCells(rle, 299); err == nil {
		t.Error("runs past the end must fail")
	}
	if _, err := DecodeCells(rle[:6], 300); err == nil {
		t.Error("runs short of the end must fail")
	}
	ed := []Edit{{Index: 513, Colour: 7}, {Index: 0, Colour: 0}}
	back2, err := DecodeEdits(EncodeEdits(ed))
	if err != nil || len(back2) != 2 || back2[0] != ed[0] || back2[1] != ed[1] {
		t.Fatalf("edits %v %v", back2, err)
	}
	if _, err := DecodeEdits([]byte{1, 2}); !errors.Is(err, ErrBadInput) {
		t.Error("partial edit")
	}
	if _, err := DecodeEdits(make([]byte, (contract.MaxBuildEdits+1)*contract.BuildEditBytes)); !errors.Is(err, ErrBadInput) {
		t.Error("too many edits in a message")
	}
}

func TestCanvasLoad(t *testing.T) {
	e := canvasEngine(t, `"vars": {}`)
	full := e.Full(0).Canvases
	small := full["small"]
	cells, _ := DecodeCells(small.Cells, 8)
	if cells[0] != 1 || small.Everyone || full["bench"].Everyone != true {
		t.Fatalf("starting canvases %+v", full)
	}
	if b := e.p.blueprints["blueprints/tower.vox"]; b == nil || b.size != [3]int{1, 3, 2} || b.count != 4 {
		t.Fatalf("tower blueprint %+v", b)
	} else if b.at(0, 2, 1) != 2 || b.at(0, 0, 0) != 1 || b.at(0, 1, 0) != 0 {
		t.Errorf("tower axes: %v", b.cells)
	}
	// Turned 90 degrees about at: the box spans -z.
	sc := e.p.Public.Canvases["small"]
	lo, hi := sc.Box()
	if !near3(lo, [3]float64{5, 0, -0.5}) || !near3(hi, [3]float64{5.5, 0.5, 0}) {
		t.Errorf("small box %v %v", lo, hi)
	}
	sc.Range = 0 // the default, 4 m
	for x, want := range map[float64]bool{9.4: true, 9.6: false} {
		if got := sc.InReach([3]float64{x, 0, -0.2}, 0); got != want {
			t.Errorf("in reach from x %v: %v", x, got)
		}
	}
	if !sc.InReach([3]float64{9.6, 0, -0.2}, 0.5) {
		t.Error("slack is not added to the reach")
	}

	bad := map[string]string{
		`"x": {"at": [0,0,0], "size": [33,1,1], "voxel": 0.25, "palette": ["#fff000"]}`:                                             `1 to 32`,
		`"x": {"at": [0,0,0], "size": [4,4,4], "voxel": 2, "palette": ["#fff000"]}`:                                                 `voxel must be`,
		`"x": {"at": [0,0,0], "size": [4,4,4], "voxel": 0.5, "yaw": 45, "palette": ["#fff000"]}`:                                    `yaw must be`,
		`"x": {"at": [0,0,0], "size": [4,4,4], "voxel": 0.5, "palette": "nope"}`:                                                    `not in palettes`,
		`"x": {"at": [0,0,0], "size": [4,4,4], "voxel": 0.5, "palette": ["red"]}`:                                                   `must be #rrggbb`,
		`"x": {"at": [0,0,0], "size": [4,4,4], "voxel": 0.5, "palette": ["#fff000"], "builders": "some"}`:                           `builders must be`,
		`"x": {"at": [0,0,0], "size": [4,4,4], "voxel": 0.5, "palette": ["#fff000"], "initial": "blueprints/tower.vox"}`:            `uses colour 2`,
		`"x": {"at": [0,0,0], "size": [1,1,1], "voxel": 0.5, "palette": ["#fff000", "#000000"], "initial": "blueprints/tower.vox"}`: `larger than the canvas`,
		`"x": {"at": [0,0,0], "size": [4,4,4], "voxel": 0.5, "palette": ["#fff000"], "initial": "gone.vox"}`:                        `gone.vox`,
	}
	for def, want := range bad {
		_, problems := LoadBytes([]byte(`{"format": "webspace-logic/1", "canvases": {`+def+`}}`), nil, canvasFiles())
		if !strings.Contains(strings.Join(problems, "\n"), want) {
			t.Errorf("%s: want %q, got %v", def, want, problems)
		}
	}
	_, problems := LoadBytes([]byte(canvasPublic), []byte(rulesJSON(`"rules": [{"when": "canvas.changed",
	  "canvas": "nope", "do": [{"canvas_clear": "bench"}]}]`)), canvasFiles())
	if !strings.Contains(strings.Join(problems, "\n"), `.canvas "nope" is not a canvas`) {
		t.Errorf("unknown canvas filter: %v", problems)
	}
	_, problems = LoadBytes([]byte(canvasPublic), []byte(rulesJSON(`"rules": [{"when": "room.start",
	  "do": [{"canvas_store": "bench", "slot": "'a'", "player": true}]}]`)), canvasFiles())
	if len(problems) == 0 {
		t.Error("canvas_store player outside a player event must be refused")
	}
}

// TestCanvasChecks covers what wsd validate adds (0.4.0 M21.22): overlapping
// canvases, blueprints named by rules, and the advice in CanvasNotes.
func TestCanvasChecks(t *testing.T) {
	overlapping := `{"format": "webspace-logic/1", "canvases": {
	  "a": {"at": [0, 0, 0], "size": [4, 4, 4], "voxel": 0.5, "palette": ["#ffffff"]},
	  "b": {"at": [1.5, 1, 1.5], "size": [4, 4, 4], "voxel": 0.5, "palette": ["#ffffff"]},
	  "c": {"at": [4, 0, 4], "size": [4, 4, 4], "voxel": 0.5, "palette": ["#ffffff"], "yaw": 180}}}`
	_, problems := LoadBytes([]byte(overlapping), nil, nil)
	got := strings.Join(problems, "\n")
	if !strings.Contains(got, "canvases a and b overlap") || !strings.Contains(got, "canvases b and c overlap") ||
		strings.Contains(got, "a and c") {
		t.Errorf("overlaps (c turns away from a, so they only touch): %v", problems)
	}
	for rules, want := range map[string]string{
		`{"canvas_ghost": "bench", "blueprint": "'blueprints/gone.vox'"}`:  `"blueprints/gone.vox" is not a blueprint`,
		`{"canvas_ghost": "small", "blueprint": "'blueprints/tower.vox'"}`: `does not fit canvas small`,
	} {
		_, problems := LoadBytes([]byte(canvasPublic), []byte(rulesJSON(`"rules": [{"when": "room.start", "do": [`+
			rules+`]}]`)), canvasFiles())
		if !strings.Contains(strings.Join(problems, "\n"), want) {
			t.Errorf("%s: want %q, got %v", rules, want, problems)
		}
	}
	files := canvasFiles()
	files["blueprints/long.vox"] = voxfile.Write(&voxfile.World{Size: [3]int{5, 1, 1}, Cells: []uint8{1, 1, 1, 1, 1}})
	p, problems := LoadBytes([]byte(canvasPublic), []byte(rulesJSON(`"rules": [{"when": "room.start",
	  "do": [{"canvas_ghost": "bench", "blueprint": "'blueprints/tower.vox'"}]}]`)), files)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	notes := strings.Join(p.CanvasNotes(), "\n")
	for _, want := range []string{
		"canvas bench: 4x4x4 cells of 0.25 m (1 x 1 x 1 m), 3 colours, 0 blocks and 0 of 6000 faces at the start",
		"canvas small: nobody may build on it and no rule changes it",
		"blueprints/long.vox: 5x1x1 cells using colour 1 fits no canvas",
	} {
		if !strings.Contains(notes, want) {
			t.Errorf("notes want %q:\n%s", want, notes)
		}
	}
	if strings.Contains(notes, "tower.vox") || strings.Contains(notes, "canvas bench: nobody") {
		t.Errorf("tower fits bench, and everyone may build there:\n%s", notes)
	}
	if !strings.Contains(p.Summary(), "2 canvases (72 cells), 3 blueprints") {
		t.Errorf("summary %q", p.Summary())
	}
	p, _ = LoadBytes([]byte(canvasPublic), []byte(rulesJSON(`"rules": [{"when": "room.start",
	  "do": [{"canvas_allow": "{{'sm' + 'all'}}", "who": "'everyone'"}]}]`)), canvasFiles())
	if p == nil || strings.Contains(strings.Join(p.CanvasNotes(), "\n"), "nobody may build") {
		t.Error("a rule naming a canvas by template may change any canvas")
	}
}

func near3(a, b [3]float64) bool {
	for k := range 3 {
		if d := a[k] - b[k]; d > 1e-9 || d < -1e-9 {
			return false
		}
	}
	return true
}

func TestCanvasBuild(t *testing.T) {
	e := canvasEngine(t, `"vars": {"placed": 0, "erased": 0, "count": 0, "by": 0, "events": 0},
	  "rules": [{"when": "canvas.changed", "canvas": "bench", "do": [
	    {"add": "placed", "by": "event.placed"}, {"add": "erased", "by": "event.erased"},
	    {"set": "count", "to": "event.count"}, {"set": "by", "to": "event.who"}, {"add": "events"}]}]`)
	e.Join(1, "key-ada", "ada")
	e.Join(2, "key-bo", "bo")
	e.Move(1, [3]float64{0.5, 0, 2})
	e.Move(2, [3]float64{20, 0, 20})
	e.TakeChanges()

	// Two messages in a tick: one batch, one event.
	if err := e.Build(1, "bench", 1, edits(0, 1, 1, 2)); err != nil {
		t.Fatal(err)
	}
	if err := e.Build(1, "bench", 2, edits(1, 3, 2, 1)); err != nil {
		t.Fatal(err)
	}
	b := e.TakeCanvasBatches()
	if len(b) != 1 || b[0].Seq != 2 || b[0].Rev != 2 || len(b[0].Edits) != 4 || b[0].By != 1 {
		t.Fatalf("batches %+v", b)
	}
	e.Tick(50 * time.Millisecond)
	if varOf(t, e, "placed") != "4" || varOf(t, e, "count") != "3" || varOf(t, e, "by") != "1" ||
		varOf(t, e, "events") != "1" {
		t.Fatalf("event: placed %s count %s by %s events %s", varOf(t, e, "placed"), varOf(t, e, "count"),
			varOf(t, e, "by"), varOf(t, e, "events"))
	}
	if ch := e.TakeChanges(); len(ch.Canvases) != 0 {
		t.Errorf("edits travel in batches, not in changes: %+v", ch.Canvases)
	}

	// Refusals still echo, empty, so the builder's app rolls back.
	for _, c := range []struct {
		id   uint32
		ed   []byte
		want error
	}{
		{2, edits(5, 1), ErrTooFar},
		{1, edits(64, 1), ErrBadInput}, // past the last cell
		{1, edits(5, 4), ErrBadInput},  // past the palette
		{1, []byte{1}, ErrBadInput},    // torn
		{9, edits(5, 1), ErrUnknownPlayer},
	} {
		err := e.Build(c.id, "bench", 7, c.ed)
		if !errors.Is(err, c.want) {
			t.Errorf("build %v by %d: %v, want %v", c.ed, c.id, err, c.want)
		}
		b := e.TakeCanvasBatches()
		if c.want == ErrUnknownPlayer {
			if len(b) != 0 {
				t.Errorf("no echo for a stranger: %+v", b)
			}
			continue
		}
		if len(b) != 1 || len(b[0].Edits) != 0 || b[0].Seq != 7 || b[0].Rev != 2 {
			t.Errorf("refusal echo %+v", b)
		}
	}
	if err := e.Build(1, "nope", 1, edits(0, 1)); !errors.Is(err, ErrUnknownTarget) {
		t.Errorf("unknown canvas: %v", err)
	}
	if err := e.Build(1, "small", 1, edits(0, 0)); !errors.Is(err, ErrNotBuilder) {
		t.Errorf("small is for nobody: %v", err)
	}
	e.TakeCanvasBatches()

	// Erasing, and a no-op that changes nothing.
	if err := e.Build(1, "bench", 8, edits(0, 0, 3, 0)); err != nil {
		t.Fatal(err)
	}
	if b := e.TakeCanvasBatches(); len(b) != 1 || len(b[0].Edits) != 1 || b[0].Rev != 3 {
		t.Fatalf("erase batch %+v", b)
	}
	e.Tick(100 * time.Millisecond)
	if varOf(t, e, "erased") != "1" || varOf(t, e, "count") != "2" || varOf(t, e, "events") != "2" {
		t.Errorf("after erase: erased %s count %s", varOf(t, e, "erased"), varOf(t, e, "count"))
	}
	full := e.Full(0).Canvases["bench"]
	cells, _ := DecodeCells(full.Cells, 64)
	if full.Rev != 3 || cells[0] != 0 || cells[1] != 3 || cells[2] != 1 {
		t.Errorf("full bench rev %d cells %v", full.Rev, cells[:4])
	}
}

func TestCanvasFaceCap(t *testing.T) {
	pub := `{"format": "webspace-logic/1", "canvases": {"big": {"at": [0,0,0], "size": [32, 32, 32],
	  "voxel": 0.0625, "palette": ["#ffffff"], "builders": "everyone"}}}`
	p, problems := LoadBytes([]byte(pub), nil, nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	e := NewEngine(p, Options{Seed: 1})
	e.Start(0)
	e.Join(1, "k", "ada")
	e.Move(1, [3]float64{1, 0, 1})
	c := p.Public.Canvases["big"]
	// Lone cubes on every other cell: six faces each.
	var all []Edit
	for y := 0; y < 32; y += 2 {
		for z := 0; z < 32; z += 2 {
			for x := 0; x < 32; x += 2 {
				all = append(all, Edit{Index: uint16(c.Index(x, y, z)), Colour: 1})
			}
		}
	}
	var last error
	for i := 0; i < len(all); i += contract.MaxBuildEdits {
		last = e.Build(1, "big", uint32(i), EncodeEdits(all[i:min(i+contract.MaxBuildEdits, len(all))]))
		if last != nil {
			break
		}
	}
	if !errors.Is(last, ErrTooDetailed) {
		t.Fatalf("got %v, want ErrTooDetailed", last)
	}
	cv := e.canvases["big"]
	if cv.faces > contract.MaxCanvasFaces || cv.count != contract.MaxCanvasFaces/6 {
		t.Errorf("faces %d count %d", cv.faces, cv.count)
	}
	if f, n := countFaces(cv.cells, cv.def); f != cv.faces || n != cv.count {
		t.Errorf("incremental faces %d/%d, counted %d/%d", cv.faces, cv.count, f, n)
	}
	// Erasing always takes faces away, so it is allowed at the cap.
	if err := e.Build(1, "big", 9999, edits(c.Index(0, 0, 0), 0)); err != nil {
		t.Errorf("erasing at the cap: %v", err)
	}
}

func TestCanvasActions(t *testing.T) {
	e := canvasEngine(t, `"vars": {},
	  "rules": [
	    {"when": "emit", "name": "allow", "do": [{"canvas_allow": "small", "who": "[2, 'k-extra']"}]},
	    {"when": "emit", "name": "dress", "do": [{"canvas_label": "small", "text": "{{3 * 2}} blocks"},
	      {"canvas_ghost": "small", "blueprint": "'blueprints/one.vox'"}, {"canvas_owner": "small", "who": 2}]},
	    {"when": "emit", "name": "copy", "do": [{"canvas_copy": "bench", "from": "small"}]},
	    {"when": "emit", "name": "clear", "do": [{"canvas_clear": "bench"}]},
	    {"when": "emit", "name": "load", "do": [{"canvas_load": "{{'bench'}}", "slot": "'room1'"}]},
	    {"when": "emit", "name": "drop", "do": [{"canvas_drop": "'room1'"}]},
	    {"when": "emit", "name": "badghost", "do": [{"canvas_ghost": "small", "blueprint": "'blueprints/' + 'tower.vox'"}]},
	    {"when": "interact", "target": "desk", "do": [{"canvas_store": "bench", "slot": "'room1'"},
	      {"canvas_store": "bench", "slot": "'mine:' + 'key'", "player": true}]}]`)
	e.Join(1, "key", "ada")
	e.Join(2, "key-bo", "bo")
	e.Move(1, [3]float64{0.5, 0, 0.5})
	e.TakeChanges()

	e.fire(event{kind: "emit", name: "allow"})
	ch := e.TakeChanges().Canvases["small"]
	if ch.Cells != nil || ch.Everyone || len(ch.Builders) != 2 || !ch.CanBuild(KeyID("key-bo")) ||
		!ch.CanBuild("k-extra") || ch.CanBuild(KeyID("key")) {
		t.Fatalf("allow: %+v", ch)
	}
	e.fire(event{kind: "emit", name: "dress"})
	ch = e.TakeChanges().Canvases["small"]
	if ch.Label != "6 blocks" || ch.Ghost != "blueprints/one.vox" || ch.Owner != KeyID("key-bo") {
		t.Fatalf("dress: %+v", ch)
	}
	e.fire(event{kind: "emit", name: "badghost"})
	if errs := e.TakeErrors(); len(errs) != 1 || !strings.Contains(errs[0], "does not fit") {
		t.Errorf("tower ghost on a 2x2x2 one-colour canvas: %v", errs)
	}

	// Copy small (one cube at the corner) into bench: cells come along.
	e.fire(event{kind: "emit", name: "copy"})
	ch = e.TakeChanges().Canvases["bench"]
	cells, err := DecodeCells(ch.Cells, 64)
	if err != nil || cells[0] != 1 || ch.Rev != 1 {
		t.Fatalf("copy: %+v %v", ch, err)
	}
	// Build the rest of the tower by hand: three colour-2 cubes at (0, y, 1).
	bench := e.p.Public.Canvases["bench"]
	if err := e.Build(1, "bench", 1, edits(bench.Index(0, 0, 1), 2, bench.Index(0, 1, 1), 2, bench.Index(3, 3, 3), 1)); err != nil {
		t.Fatal(err)
	}
	e.Tick(50 * time.Millisecond)
	if err := e.Interact(1, "desk", -1); err != nil {
		t.Fatal(err)
	}
	if got := evalIn(t, e, "canvas_match('bench', 'blueprints/tower.vox')"); got != `{"correct":3,"extra":1,"missing":1,"percent":60}` {
		t.Errorf("match %s", got)
	}
	if got := evalIn(t, e, "canvas_slot('room1')"); got != `{"count":4,"saved_at":1800000000}` {
		t.Errorf("slot %s", got)
	}
	if got := evalIn(t, e, "canvas_slot('mine:key')"); got != `{"count":4,"saved_at":1800000000}` {
		t.Errorf("player slot %s", got)
	}
	if sl := e.memSlots["mine:key"]; sl.Owner != KeyID("key") || e.memSlots["room1"].Owner != "" {
		t.Errorf("slot owners %+v", e.memSlots)
	}
	if got := evalIn(t, e, "blueprint_size('blueprints/tower.vox')"); got != `{"count":4,"x":1,"y":3,"z":2}` {
		t.Errorf("blueprint size %s", got)
	}
	if evalIn(t, e, "canvas_count('bench')") != "4" {
		t.Errorf("count %s", evalIn(t, e, "canvas_count('bench')"))
	}

	// Clear, then load the slot back.
	e.fire(event{kind: "emit", name: "clear"})
	if evalIn(t, e, "canvas_count('bench')") != "0" {
		t.Errorf("after clear %s", evalIn(t, e, "canvas_count('bench')"))
	}
	e.fire(event{kind: "emit", name: "load"})
	if evalIn(t, e, "canvas_count('bench')") != "4" {
		t.Errorf("after load %s", evalIn(t, e, "canvas_count('bench')"))
	}
	e.fire(event{kind: "emit", name: "drop"})
	if evalIn(t, e, "canvas_slot('room1')") != "null" {
		t.Errorf("dropped slot %s", evalIn(t, e, "canvas_slot('room1')"))
	}
	if errs := e.TakeErrors(); len(errs) != 0 {
		t.Errorf("errors %v", errs)
	}
}

func TestCanvasPlayerSlotLimit(t *testing.T) {
	e := canvasEngine(t, `"vars": {"i": 0}, "rules": [{"when": "interact", "target": "desk", "do": [
	  {"add": "i"}, {"canvas_store": "bench", "slot": "'p' + i", "player": true}]}]`)
	e.Join(1, "key", "ada")
	e.Move(1, [3]float64{0, 0, 0})
	for range MaxPlayerSlots {
		if err := e.Interact(1, "desk", -1); err != nil {
			t.Fatal(err)
		}
	}
	if errs := e.TakeErrors(); len(errs) != 0 {
		t.Fatalf("errors %v", errs)
	}
	e.Interact(1, "desk", -1)
	if errs := e.TakeErrors(); len(errs) != 1 || !strings.Contains(errs[0], "at most") {
		t.Errorf("slot %d: %v", MaxPlayerSlots+1, errs)
	}
}

func TestCanvasStateJSON(t *testing.T) {
	e := canvasEngine(t, `"vars": {}`)
	b, _ := json.Marshal(e.Full(0).Canvases["small"])
	if string(b) != `{"rev":0,"size":[2,2,2],"cells":"AAEGAA=="}` {
		t.Errorf("small %s", b)
	}
}

// FuzzCanvasWire feeds the room arbitrary edit and cell bytes from apps
// and the store: decoding must never panic, and good bytes round-trip.
func FuzzCanvasWire(f *testing.F) {
	f.Add([]byte{1, 0, 2, 0, 0, 0}, 8)
	f.Add([]byte{255, 0, 40, 0, 0, 9}, 300)
	f.Add([]byte{}, 0)
	f.Fuzz(func(t *testing.T, b []byte, n int) {
		if ed, err := DecodeEdits(b); err == nil && !bytes.Equal(EncodeEdits(ed), b) {
			t.Fatalf("edits % x", b)
		}
		if n < 0 || n > contract.MaxCanvasCells {
			return
		}
		if cells, err := DecodeCells(b, n); err == nil {
			if len(cells) != n {
				t.Fatalf("%d cells, want %d", len(cells), n)
			}
			back, err := DecodeCells(EncodeCells(cells), n)
			if err != nil || !bytes.Equal(back, cells) {
				t.Fatalf("cells % x", b)
			}
		}
	})
}

// A saved canvas keeps its size, so one logic.json made smaller or larger
// keeps the blocks that still fit.
func TestSavedCanvasResized(t *testing.T) {
	e := canvasEngine(t, `"saved": ["bench"]`)
	old := &Canvas{Size: [3]int{2, 1, 2}}
	cells := []byte{1, 2, 3, 1} // (0,0,0) (1,0,0) (0,0,1) (1,0,1)
	size, back, err := UnpackCanvas(PackCanvas(old.Size, cells))
	if err != nil || size != old.Size || !bytes.Equal(back, cells) {
		t.Fatalf("round trip %v %v %v", size, back, err)
	}
	e.loadCanvasCells("bench", PackCanvas(old.Size, cells))
	bench := e.p.Public.Canvases["bench"]
	got := e.canvases["bench"].cells
	if got[bench.Index(1, 0, 0)] != 2 || got[bench.Index(0, 0, 1)] != 3 || got[bench.Index(1, 0, 1)] != 1 ||
		e.canvases["bench"].count != 4 {
		t.Errorf("fitted cells %v", got[:8])
	}
	if _, _, err := UnpackCanvas([]byte{2, 2}); err == nil {
		t.Error("short record read")
	}
}
