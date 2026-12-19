package protogo

import (
	"encoding/hex"
	"os"
	"reflect"
	"strings"
	"testing"

	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/proto/go/wsproto"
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
	if gotIn, ok := ReadLogicInput(decodeOK(t, EncodeLogicInput(b, in))); !ok || gotIn != in {
		t.Errorf("logic input %+v", gotIn)
	}
	for _, i := range []uint32{0, 23} {
		item := LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "plots", HasIndex: true, Index: i}
		if gotIn, ok := ReadLogicInput(decodeOK(t, EncodeLogicInput(b, item))); !ok || gotIn != item {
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
	goldenLogicPath   = "../testdata/golden_logic_state.hex"
	goldenLogicV4Path = "../testdata/golden_logic_state_v4.hex"
)

// TestGoldenLogicState checks the version 3 frame the C++ test decodes: it
// was written by a version 3 server and must still read the same (no
// portals). The version 4 frame is rewritten with -update.
func TestGoldenLogicState(t *testing.T) {
	golden(t, goldenLogicPath, goldenLogicState(), wsproto.ProtocolVersionV3, false)
	golden(t, goldenLogicV4Path, goldenLogicStateV4(), wsproto.ProtocolVersionCurrent, *update)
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
