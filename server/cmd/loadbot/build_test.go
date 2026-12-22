package main

import (
	mrand "math/rand/v2"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// A build step places its blocks at its rate in messages of at most 64
// edits, on a canvas the room lets the bot build on, and is skipped where
// it may not (0.4.0 M21.25).
func TestPlayerBuilds(t *testing.T) {
	s := script(t, `{"format": "webspace-bots/1",
		"steps": [{"build": "*", "blocks": 100, "per_second": 40, "colours": [2, 3], "erase": 0.25}, {"wait": [1]}]}`)
	if err := s.check(); err != nil {
		t.Fatal(err)
	}
	p := newPlayer(s)
	rng := mrand.New(mrand.NewPCG(1, 2))
	var inputs []protogo.LogicInput
	run := func(seconds float64) {
		for range int(seconds * 20) {
			if _, _, in := p.tick(0.05, [3]float64{}, rng); in != nil {
				inputs = append(inputs, *in)
			}
		}
	}
	run(0.5)
	if _, skips, _ := p.stats(); skips != 1 || len(inputs) != 0 {
		t.Fatalf("no canvas yet: skips %d, inputs %d", skips, len(inputs))
	}
	p.readPanes(protogo.LogicState{Full: true, Canvases: []protogo.LogicCanvas{
		{Name: "a", Size: [3]uint8{4, 4, 4}},
		{Name: "b", Size: [3]uint8{4, 4, 4}, CanBuild: true},
		{Name: "c", Size: [3]uint8{2, 2, 2}, CanBuild: true, Mine: true}}})
	run(0.5) // the rest of the wait
	run(2.7) // building on c (its own) at 40 a second, then waiting again
	_, _, edits := p.stats()
	if edits != 100 {
		t.Fatalf("placed %d blocks in %d messages, want 100", edits, len(inputs))
	}
	erased, seqs := 0, map[uint32]bool{}
	for _, in := range inputs {
		if in.Kind != wsproto.LogicInputKindBuild || in.Target != "c" || len(in.Edits) == 0 || len(in.Edits) > contract.MaxBuildEdits*contract.BuildEditBytes {
			t.Fatalf("input %+v", in)
		}
		seqs[in.Seq] = true
		for i := 0; i < len(in.Edits); i += 3 {
			idx, colour := int(in.Edits[i])|int(in.Edits[i+1])<<8, in.Edits[i+2]
			if idx >= 8 || (colour != 0 && colour != 2 && colour != 3) {
				t.Fatalf("edit %d colour %d on a 2x2x2 canvas", idx, colour)
			}
			if colour == 0 {
				erased++
			}
		}
	}
	if len(seqs) != len(inputs) || erased == 0 || erased > 50 {
		t.Errorf("%d messages with %d sequence numbers, %d erased", len(inputs), len(seqs), erased)
	}
	if len(inputs) < 40 {
		t.Errorf("40 a second at 20 ticks a second is 2 a message: %d messages", len(inputs))
	}

	for body, want := range map[string]string{
		`{"build": "a", "per_second": 5}`:                              "blocks",
		`{"build": "a", "blocks": 5}`:                                  "per_second",
		`{"build": "a", "blocks": 5, "per_second": 9999}`:              "per_second",
		`{"build": "a", "blocks": 5, "per_second": 5, "colours": [0]}`: "colours",
		`{"build": "a", "blocks": 5, "per_second": 5, "erase": 2}`:     "erase",
	} {
		bad := script(t, `{"format": "webspace-bots/1", "steps": [`+body+`]}`)
		if err := bad.check(); err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("%s: %v, want %q", body, err, want)
		}
	}
}

// With the space's logic.json read, a build step skips a canvas out of
// reach (the room would refuse it, and refusals are strikes) and "*" picks
// one within reach.
func TestPlayerBuildsWithinReach(t *testing.T) {
	pub, err := logic.ParsePublic([]byte(`{"format": "webspace-logic/1", "canvases": {
		"near": {"at": [0, 0, 0], "size": [16, 16, 16], "voxel": 0.25, "palette": "p"},
		"far": {"at": [40, 0, 0], "size": [16, 16, 16], "voxel": 0.25, "palette": "p", "range": 2}}}`))
	if err != nil {
		t.Fatal(err)
	}
	s := script(t, `{"format": "webspace-bots/1", "steps": [{"build": "*", "blocks": 4, "per_second": 40}]}`)
	s.stands = pub.Canvases
	p := newPlayer(s)
	p.readPanes(protogo.LogicState{Full: true, Canvases: []protogo.LogicCanvas{
		{Name: "near", Size: [3]uint8{16, 16, 16}, CanBuild: true},
		{Name: "far", Size: [3]uint8{16, 16, 16}, CanBuild: true, Mine: true}}})
	if name, _, ok := p.buildTarget("*", [3]float64{2, 0, 6}); !ok || name != "near" {
		t.Errorf("from by near: %q %v, want near (far is out of reach, though its own)", name, ok)
	}
	if _, _, ok := p.buildTarget("far", [3]float64{2, 0, 6}); ok {
		t.Error("built on far from 36 m away")
	}
	if name, _, ok := p.buildTarget("*", [3]float64{39, 0, 2}); !ok || name != "far" {
		t.Errorf("by far: %q %v", name, ok)
	}
}
