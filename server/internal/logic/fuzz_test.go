package logic

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

// FuzzLoadAndRun loads arbitrary rules against the demo's logic.json and,
// when they load, runs a few events: nothing may panic, and logic must stay
// within its limits.
func FuzzLoadAndRun(f *testing.F) {
	pub, err := os.ReadFile(filepath.Join("testdata", "demo", "logic.json"))
	if err != nil {
		f.Fatal(err)
	}
	demo, err := os.ReadFile(filepath.Join("testdata", "demo", "logic", "rules.json"))
	if err != nil {
		f.Fatal(err)
	}
	f.Add(demo)
	f.Add([]byte(`{"format":"webspace-rules/1","vars":{"n":0},"rules":[{"when":"room.start","do":[{"emit":"x"}]},{"when":"emit","name":"x","do":[{"add":"n"},{"emit":"x"}]}]}`))
	f.Add([]byte(`{"format":"webspace-rules/1","vars":{"l":[]},"rules":[{"when":"player.join","do":[{"push":"l","value":"[l, l]"}]}]}`))
	f.Fuzz(func(t *testing.T, rules []byte) {
		p, problems := LoadBytes(pub, rules, nil)
		if p == nil {
			if len(problems) == 0 {
				t.Fatal("no program and no problems")
			}
			return
		}
		e := NewEngine(p, Options{Seed: 1})
		e.Start(0)
		for i := uint32(1); i <= 3; i++ {
			e.Join(i, "k", "p")
			e.Move(i, [3]float64{0, 0, 0})
		}
		for tick := 1; tick <= 10; tick++ {
			e.Tick(time.Duration(tick) * 50 * time.Millisecond)
			_ = e.Interact(1, "button", -1)
			_ = e.PaneButton(2, "answers", "choice", "b")
		}
		e.Leave(1)
		if e.varBytes > MaxVarBytes {
			t.Fatalf("variables use %d bytes", e.varBytes)
		}
		_ = e.TakeChanges()
		_ = e.Full(2)
	})
}
