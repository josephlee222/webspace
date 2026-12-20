package main

import (
	"encoding/json"
	mrand "math/rand/v2"
	"os"
	"path/filepath"
	"strings"
	"testing"

	protogo "github.com/josephlee222/webspace/proto/go"
	"github.com/josephlee222/webspace/proto/go/wsproto"
)

func script(t *testing.T, body string) *playScript {
	t.Helper()
	var s playScript
	if err := json.Unmarshal([]byte(body), &s); err != nil {
		t.Fatal(err)
	}
	return &s
}

func TestPlayScriptProblems(t *testing.T) {
	head := `"format": "webspace-bots/1", "places": {"a": [[1, 0, 0]]}`
	cases := map[string]string{
		`"format": "x", "steps": [{"wait": [1]}]`:                                  "format",
		head + `, "steps": []`:                                                     "steps",
		`"format": "webspace-bots/1", "places": {"a": []}, "steps": [{"go": "a"}]`: "no points",
		head + `, "steps": [{"go": "b"}]`:                                          `no place "b"`,
		head + `, "steps": [{"go": "a", "wait": [1]}]`:                             "exactly one",
		head + `, "steps": [{"interact": "x", "index": true}, {"go": "a"}]`:        "index needs a go",
		head + `, "steps": [{"press": "p"}, {"wait": [1]}]`:                        "needs a button",
		head + `, "steps": [{"wait": [2, 1]}]`:                                     "wait is",
		head + `, "steps": [{"press": "p", "button": "b"}, {"wait": [0]}]`:         "no step takes time",
	}
	for body, want := range cases {
		if err := script(t, "{"+body+"}").check(); err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("%s: error %v, want %q", body, err, want)
		}
	}
	ok := script(t, `{"format": "webspace-bots/1", "places": {"a": [[1, 0, 0]]},
		"steps": [{"go": "a"}, {"interact": "x", "index": true}, {"press": "p", "button": "b"}]}`)
	if err := ok.check(); err != nil {
		t.Fatal(err)
	}
}

func TestLoadPlayFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bots.json")
	_ = os.WriteFile(path, []byte(`{"format": "webspace-bots/1", "steps": [{"wait": [1]}]}`), 0o644)
	if _, err := loadPlay(path); err != nil {
		t.Fatal(err)
	}
	if _, err := loadPlay(filepath.Join(t.TempDir(), "missing.json")); err == nil {
		t.Fatal("a missing file loaded")
	}
	if code := run([]string{"-play", path + ".nope"}, &strings.Builder{}, &strings.Builder{}); code != 2 {
		t.Fatalf("exit %d for a missing script", code)
	}
}

// One bot walks to a plot, presses it with that plot's index, presses the
// pane's button only once the room shows the pane, and starts over.
func TestPlayerRunsScript(t *testing.T) {
	s := script(t, `{"format": "webspace-bots/1",
		"places": {"plots": [[0, 0, 4], [0, 0, 4]]},
		"steps": [{"go": "plots"}, {"interact": "plots", "index": true},
		          {"press": "plot", "button": "plant", "values": ["carrot"]}, {"wait": [0.5]}]}`)
	if err := s.check(); err != nil {
		t.Fatal(err)
	}
	p := newPlayer(s)
	rng := mrand.New(mrand.NewPCG(1, 2))
	pos := [3]float64{}
	var inputs []protogo.LogicInput
	run := func(seconds float64) {
		for range int(seconds * 20) {
			var vel [3]float64
			var in *protogo.LogicInput
			pos, vel, in = p.tick(0.05, pos, rng)
			if in != nil {
				inputs = append(inputs, *in)
			}
			if sp := vel[0]*vel[0] + vel[2]*vel[2]; sp > walkSpeed*walkSpeed+1e-9 {
				t.Fatalf("walked at %v m/s", sp)
			}
		}
	}
	run(2)
	if pos[2] >= 4 || pos[2] < 3 || len(inputs) != 0 {
		t.Fatalf("after 2 s at %v with %d inputs: want still walking", pos, len(inputs))
	}
	run(1)
	if pos != [3]float64{0, 0, 4} || len(inputs) != 1 {
		t.Fatalf("at %v with %d inputs, want there with one press", pos, len(inputs))
	}
	if in := inputs[0]; in.Kind != wsproto.LogicInputKindInteract || in.Target != "plots" || !in.HasIndex || in.Index != uint32(p.pick) {
		t.Fatalf("interact %+v (picked %d)", in, p.pick)
	}
	run(0.3) // the press is skipped (no pane yet), the wait ends, the bot is already at a plot
	if loops, skips := p.stats(); loops != 1 || skips != 2 || len(inputs) != 2 {
		t.Fatalf("loops %d skips %d inputs %d, want 1, 2 (pane not shown yet) and 2", loops, skips, len(inputs))
	}
	p.readPanes(protogo.LogicState{Full: true, Panes: []protogo.LogicPane{{Name: "plot", Visible: true, Personal: true}}})
	run(0.4)
	if len(inputs) != 4 || inputs[3].Kind != wsproto.LogicInputKindPaneButton || inputs[3].Value != "carrot" {
		t.Fatalf("inputs %+v", inputs)
	}
	p.readPanes(protogo.LogicState{Panes: []protogo.LogicPane{{Name: "plot", Visible: false}}})
	if p.shown("plot") {
		t.Fatal("a hidden pane still counts as shown")
	}
}
