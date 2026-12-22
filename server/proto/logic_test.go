package protogo

import (
	"encoding/hex"
	"os"
	"reflect"
	"strings"
	"testing"

	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/server/proto/wsproto"
)

func goldenLogicState() LogicState {
	return LogicState{
		Full:     true,
		Vars:     []LogicValue{{"presses", "3"}, {"names", `["a","b"]`}},
		Players:  []LogicPlayer{{ID: 7, Vars: []LogicValue{{"score", "500"}}}, {ID: 9}},
		Gone:     []uint32{4},
		Machines: []LogicMachine{{"quiz", "asking"}},
		Timers:   []LogicTimer{{"question", true, 1_700_000_020_000_000}, {"idle", false, 0}},
		Things: []LogicThing{
			{Name: "gate", Visible: false, HasPos: true, Pos: [3]float32{0, 3, 0.5}, MoveSeconds: 1.5,
				MoveStartUS: 1_700_000_001_000_000, Anim: "Open", Loop: true, AnimStartUS: 1_700_000_002_000_000},
			{Name: "water", Visible: true},
		},
		Lights: []LogicLight{{Name: "lamps", On: false, Color: "#ffd9a0", HasEnergy: true, Energy: 2.5}, {Name: "spot", On: true}},
		Panes: []LogicPane{
			{Name: "board", Visible: true, Data: []LogicValue{{"q", `"2+2?"`}}},
			{Name: "answers", Visible: true, Personal: true},
		},
		Paused: true,
	}
}

// goldenLogicStateV4 adds what protocol version 4 sends.
func goldenLogicStateV4() LogicState {
	s := goldenLogicState()
	s.Portals = []LogicPortal{{Name: "gallery_gate", Active: false}, {Name: "farm_gate", Active: true}}
	s.Npcs = []LogicNpc{
		{Name: "mabel", Visible: true, Avatar: "builtin:farmer", Pos: [3]float32{1, 0, 2}, Yaw: -90,
			Route: [][3]float32{{1, 0, 6}, {5, 0, 6}}, RouteStartUS: 1_700_000_000_000_000, Speed: 1.4,
			Gesture: "wave", GestureStartUS: 1_700_000_000_500_000, Say: "Hello!", SayStartUS: 1_700_000_000_500_000},
		{Name: "hen", Pos: [3]float32{9, 0, 9}},
	}
	s.Sets = []LogicSet{
		{Name: "plots", Full: true, Items: []LogicSetItem{{Index: 0, Model: "sign", Label: "For sale"},
			{Index: 1, Model: "carrot_3", Label: "Ada's plot"}, {Index: 2}}},
		{Name: "eggs", Items: []LogicSetItem{{Index: 5, Model: "egg"}}},
	}
	return s
}

func TestLogicMessagesRoundTrip(t *testing.T) {
	b := flatbuffers.NewBuilder(512)
	want := goldenLogicStateV4()
	got, ok := ReadLogicState(decodeOK(t, EncodeLogicState(b, want)))
	if !ok || !reflect.DeepEqual(got, want) {
		t.Fatalf("logic state\n got  %+v\n want %+v", got, want)
	}
	empty, ok := ReadLogicState(decodeOK(t, EncodeLogicState(b, LogicState{})))
	if !ok || !reflect.DeepEqual(empty, LogicState{}) {
		t.Errorf("empty logic state %+v", empty)
	}
	in := LogicInput{Kind: wsproto.LogicInputKindPaneButton, Target: "answers", Button: "choice", Value: "b"}
	if gotIn, ok := ReadLogicInput(decodeOK(t, EncodeLogicInput(b, in))); !ok || !reflect.DeepEqual(gotIn, in) {
		t.Errorf("logic input %+v", gotIn)
	}
	for _, i := range []uint32{0, 23} {
		item := LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "plots", HasIndex: true, Index: i}
		if gotIn, ok := ReadLogicInput(decodeOK(t, EncodeLogicInput(b, item))); !ok || !reflect.DeepEqual(gotIn, item) {
			t.Errorf("logic input with index %+v", gotIn)
		}
	}
	ef := LogicEffect{Kind: wsproto.LogicEffectKindPortal, Text: "Back", URL: "../gallery#quiz_door"}
	if gotEf, ok := ReadLogicEffect(decodeOK(t, EncodeLogicEffect(b, ef))); !ok || gotEf != ef {
		t.Errorf("logic effect %+v", gotEf)
	}
	if _, ok := ReadLogicState(decodeOK(t, EncodeLogicEffect(b, ef))); ok {
		t.Error("ReadLogicState accepted a LogicEffect")
	}
}

const (
	goldenLogicPath   = "../../proto/testdata/golden_logic_state.hex"
	goldenLogicV4Path = "../../proto/testdata/golden_logic_state_v4.hex"
	goldenLogicV5Path = "../../proto/testdata/golden_logic_state_v5.hex"
)

// goldenLogicStateV5 adds what protocol version 5 sends: canvases.
func goldenLogicStateV5() LogicState {
	s := goldenLogicStateV4()
	s.Canvases = []LogicCanvas{
		{Name: "bench1", Rev: 12, Size: [3]uint8{16, 16, 16}, HasCells: true, Cells: []byte{255, 0, 0, 3, 254, 0},
			CanBuild: true, Mine: true, Ghost: "blueprints/house.vox", Label: "Ann's bench",
			Owner: "abcdefghijkl"},
		{Name: "bench2", Rev: 3, Size: [3]uint8{8, 4, 8}},
	}
	return s
}

// TestGoldenLogicState checks the frames the C++ test decodes: the version
// 3 and 4 frames were written by servers of those versions and must still
// read the same (no portals in 3, no canvases in 4). The version 5 frame
// is rewritten with -update.
func TestGoldenLogicState(t *testing.T) {
	golden(t, goldenLogicPath, goldenLogicState(), wsproto.ProtocolVersionV3, false)
	golden(t, goldenLogicV4Path, goldenLogicStateV4(), wsproto.ProtocolVersionV4, false)
	golden(t, goldenLogicV5Path, goldenLogicStateV5(), wsproto.ProtocolVersionCurrent, *update)
}

func TestCanvasMessagesRoundTrip(t *testing.T) {
	b := flatbuffers.NewBuilder(256)
	in := LogicInput{Kind: wsproto.LogicInputKindBuild, Target: "bench1", Edits: []byte{1, 0, 3, 2, 1, 0}, Seq: 77}
	if got, ok := ReadLogicInput(decodeOK(t, EncodeLogicInput(b, in))); !ok || !reflect.DeepEqual(got, in) {
		t.Errorf("build input %+v", got)
	}
	batches := []LogicCanvasBatch{{Canvas: "bench1", Rev: 13, By: 7, Seq: 77, Edits: []byte{1, 0, 3}},
		{Canvas: "bench2", Rev: 4, By: 9, Seq: 1}}
	got, ok := ReadLogicCanvasEdits(decodeOK(t, EncodeLogicCanvasEdits(b, batches)))
	if !ok || !reflect.DeepEqual(got, batches) {
		t.Errorf("canvas edits\n got  %+v\n want %+v", got, batches)
	}
	if _, ok := ReadLogicCanvasEdits(decodeOK(t, EncodeLogicInput(b, in))); ok {
		t.Error("ReadLogicCanvasEdits accepted a LogicInput")
	}
}

func golden(t *testing.T, path string, want LogicState, v wsproto.ProtocolVersion, write bool) {
	t.Helper()
	if write {
		frame := EncodeLogicState(flatbuffers.NewBuilder(512), want)
		if err := os.WriteFile(path, []byte(hex.EncodeToString(frame)+"\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	stored, err := hex.DecodeString(strings.TrimSpace(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	if got, ok := ReadLogicState(decodeAt(t, stored, v)); !ok || !reflect.DeepEqual(got, want) {
		t.Fatalf("%s decodes to %+v; run go test -run TestGoldenLogicState -update", path, got)
	}
}
