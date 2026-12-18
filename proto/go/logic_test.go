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

func TestLogicMessagesRoundTrip(t *testing.T) {
	b := flatbuffers.NewBuilder(512)
	want := goldenLogicState()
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
	ef := LogicEffect{Kind: wsproto.LogicEffectKindPortal, Text: "Back", URL: "../gallery#quiz_door"}
	if gotEf, ok := ReadLogicEffect(decodeOK(t, EncodeLogicEffect(b, ef))); !ok || gotEf != ef {
		t.Errorf("logic effect %+v", gotEf)
	}
	if _, ok := ReadLogicState(decodeOK(t, EncodeLogicEffect(b, ef))); ok {
		t.Error("ReadLogicState accepted a LogicEffect")
	}
}

const goldenLogicPath = "../testdata/golden_logic_state.hex"

// TestGoldenLogicState writes the LogicState that the C++ test decodes
// (go test -run TestGoldenLogicState -update).
func TestGoldenLogicState(t *testing.T) {
	frame := EncodeLogicState(flatbuffers.NewBuilder(512), goldenLogicState())
	if *update {
		if err := os.WriteFile(goldenLogicPath, []byte(hex.EncodeToString(frame)+"\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	raw, err := os.ReadFile(goldenLogicPath)
	if err != nil {
		t.Fatal(err)
	}
	stored, err := hex.DecodeString(strings.TrimSpace(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	if got, ok := ReadLogicState(decodeOK(t, stored)); !ok || !reflect.DeepEqual(got, goldenLogicState()) {
		t.Fatalf("golden file decodes to %+v; run go test -run TestGoldenLogicState -update", got)
	}
}
