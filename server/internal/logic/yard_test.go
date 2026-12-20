//go:build samples

package logic

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"testing"
	"time"
)

// The Build Yard sample (samples/yard, 0.4.0 M21-B) keeps a build-off's
// votes secret until the results: from the start of building to the
// results no app is sent who built which bench, anyone's ratings but its
// own, or the sums, averages and places. Like the quiz's test it splits
// each tick's changes as the room does (public to everyone, personal panes
// to their player, effects to whom they name) and reads samples/, so it
// carries the `samples` build tag.
func TestSampleYardKeepsVotesSecretUntilTheResults(t *testing.T) {
	dir := "../../../samples/yard"
	if _, err := os.Stat(dir + "/logic.json"); err != nil {
		t.Fatalf("samples/yard/logic.json is committed with the sample: %v", err)
	}
	p, problems := Load(os.DirFS(dir), "logic.json")
	if p == nil || len(problems) > 0 {
		t.Fatalf("yard logic: %s", strings.Join(problems, "\n"))
	}
	e := NewEngine(p, Options{Seed: 5})
	now := time.Duration(0)
	e.Start(now)
	e.Tick(now)
	names := map[uint32]string{1: "Aurelia", 2: "Bertrand", 3: "Cyrano", 4: "Dmitri"} // 4 watches
	rating := map[uint32]int{1: 5, 2: 4, 3: 3, 4: 2}                                  // each voter's stars, every build
	for id := uint32(1); id <= 4; id++ {
		e.Join(id, "key-"+names[id], names[id])
	}
	// sent[id]: every message (JSON) that player's app got, once watching starts.
	watching := false
	sent := map[uint32][]string{}
	var public []*Changes
	deliver := func() {
		ch := e.TakeChanges()
		effects := e.TakeEffects()
		e.TakeCanvasBatches()
		if e.states[0] == "results" {
			watching = false // the results may tell everything
		}
		if !watching {
			return
		}
		if ch != nil {
			personal := ch.Personal
			ch.Personal = nil
			pub, _ := json.Marshal(ch)
			public = append(public, ch)
			for id := range names {
				own, _ := json.Marshal(personal[id])
				sent[id] = append(sent[id], string(pub)+string(own))
			}
		}
		for _, fx := range effects {
			b, _ := json.Marshal(fx)
			for id := range names {
				if fx.To == 0 || fx.To == id {
					sent[id] = append(sent[id], string(b))
				}
			}
		}
	}
	tick := func(d time.Duration) {
		for end := now + d; now < end; {
			now += 50 * time.Millisecond
			e.Tick(now)
			deliver()
		}
	}
	state := func() string { return e.states[0] }
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}

	for id := uint32(1); id <= 4; id++ {
		e.Move(id, [3]float64{-6.5, 0, -1.75}) // by the Build-off board
	}
	tick(100 * time.Millisecond)
	for id := uint32(1); id <= 3; id++ {
		must(e.PaneButton(id, "buildoff", "join", ""))
		tick(time.Second)
	}
	for state() != "building" {
		if now > 2*time.Minute {
			t.Fatalf("no build-off: %s", state())
		}
		tick(50 * time.Millisecond)
	}
	watching = true // from here to the results nothing may tell who built what, or the votes
	// Each builder builds a row on their ring bench (the app moves them there on the teleport).
	for id := uint32(1); id <= 3; id++ {
		ring, _ := e.byID[id].vars[p.pvarIndex["my_ring"]].Num()
		at := [][3]float64{{-27, 0, -3.75}, {-22, 0, -3.75}, {-17, 0, -3.75}}[int(ring)]
		e.Move(id, at)
		var packed []byte
		for x := 0; x < int(id)*3; x++ {
			packed = append(packed, byte(x), 0, byte(1+x%16)) // index x + 16*(z + 16*y) = x
		}
		must(e.Build(id, fmt.Sprintf("ring%d", int(ring)+1), 1, packed))
	}
	e.Move(4, [3]float64{-19.5, 0, 2}) // the watcher stands in the arena
	tick(time.Second)
	// A late joiner during building gets the whole state: still nothing.
	e.Join(5, "key-late", "late")
	full := e.Full(5)
	full.Vars = withoutEntrants(full.Vars)
	late, _ := json.Marshal(full)
	shown := "" // vote_now when the voters last rated
	for state() != "results" {
		if now > 20*time.Minute {
			t.Fatalf("no results: %s", state())
		}
		if cur := e.vars[p.varIndex["vote_now"]].String(); state() == "voting" && cur != shown {
			shown = cur
			for id := uint32(1); id <= 4; id++ {
				must(e.PaneButton(id, "vote", "stars", fmt.Sprint(rating[id]))) // own build: the rule's if says no
			}
		}
		tick(50 * time.Millisecond)
	}
	sent[5] = []string{string(late)}
	for id, msgs := range sent {
		for _, m := range msgs {
			for b := uint32(1); b <= 3; b++ {
				if strings.Contains(m, names[b]) {
					t.Errorf("player %d was sent builder %s's name before the results: %.300s", id, names[b], m)
				}
			}
			for other, r := range rating {
				if other != id && r != rating[id] && strings.Contains(m, fmt.Sprintf(`"mine":%d`, r)) {
					t.Errorf("player %d was sent player %d's rating: %.300s", id, other, m)
				}
			}
		}
	}
	allowed := map[string]bool{"theme": true, "round_n": true, "vote_now": true, "results": true, "rounds": true,
		"p_idle": true, "p_lobby": true, "p_building": true, "p_voting": true, "p_results": true}
	for _, ch := range public {
		for name, v := range ch.Vars {
			if !allowed[name] {
				t.Errorf("room variable %s was sent during the build-off: %v", name, v)
			}
			if name == "results" && v.String() != "[]" {
				t.Errorf("results were sent before the results: %v", v)
			}
		}
		for name, c := range ch.Canvases {
			if strings.HasPrefix(name, "ring") && c.Label != "" && !strings.HasPrefix(c.Label, "Build ") {
				t.Errorf("canvas %s is labelled %q during the build-off", name, c.Label)
			}
		}
	}
	// The results do tell: Aurelia's 9 blocks got 4, 3 and 2 stars from the
	// others (3), Bertrand's 5, 3, 2 (3.33), Cyrano's 5, 4, 2 (3.67).
	results := e.vars[p.varIndex["results"]].String()
	c, b, a := strings.Index(results, "Cyrano"), strings.Index(results, "Bertrand"), strings.Index(results, "Aurelia")
	if c < 0 || !(c < b && b < a) {
		t.Errorf("results %s, want Cyrano, Bertrand, Aurelia", results)
	}
}

// withoutEntrants drops the build-off's joiners, which the board lists by
// name on purpose (before anyone has a bench).
func withoutEntrants[V any](vars map[string]V) map[string]V {
	out := map[string]V{}
	for k, v := range vars {
		if k != "entrants" {
			out[k] = v
		}
	}
	return out
}
