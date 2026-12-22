package room

import (
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/store"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// keepOpen is a store a Registry cannot close, so a test can read it after
// the manager shut down.
type keepOpen struct{ store.Store }

func (keepOpen) Close() error { return nil }

// Two instances of one space share a saved counter, and closing the
// manager (wsd shutting down) writes it.
func TestSavedVarsAcrossInstances(t *testing.T) {
	p, problems := logic.LoadBytes([]byte(`{"format": "webspace-logic/1", "interactables": {"button": {"at": [0,0,0]}}}`),
		[]byte(`{"format": "webspace-rules/1", "vars": {"presses": 0}, "saved": ["presses"],
		  "rules": [{"when": "interact", "target": "button", "do": [{"add": "presses"}]}]}`), nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	mem := store.NewMemory()
	reg := saved.New(saved.Config{Open: func() (store.Store, error) { return keepOpen{mem}, nil }})
	m := newManager(t, Options{Saved: reg, Logic: func(string) (*logic.Program, []string) { return p, nil }})
	one := plaza
	one.MaxUsers = 1 // each visitor gets an instance of their own
	a, b := newLogicFake(t, "a"), newLogicFake(t, "b")
	ra, _ := join(t, m, one, a)
	rb, _ := join(t, m, one, b)
	if ra == rb {
		t.Fatal("one instance")
	}
	a.nextState(func(protogo.LogicState) bool { return true })
	b.nextState(func(protogo.LogicState) bool { return true })
	moveTo(ra, a, 1, [3]float64{0, 1, 0})
	ra.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "button"})
	if st := a.nextState(func(s protogo.LogicState) bool { return value(s.Vars, "presses") != "" }); value(st.Vars, "presses") != "1" {
		t.Fatalf("own instance got %+v", st.Vars)
	}
	st := b.nextState(func(s protogo.LogicState) bool { return value(s.Vars, "presses") != "" })
	if value(st.Vars, "presses") != "1" {
		t.Fatalf("other instance got %+v", st.Vars)
	}
	waitFor(t, func() bool {
		d := m.Details()
		return len(d) == 2 && d[0].Logic == "on" && d[1].Logic == "on"
	})
	m.Close()
	if raw, _ := mem.Get(saved.RoomPrefix("/plaza") + "presses"); string(raw) != "1" {
		t.Fatalf("stored %q", raw)
	}
}

// A creator draft's rooms (Options.Throwaway) save nothing: the store
// stays empty however many presses there are.
func TestThrowawaySavesNothing(t *testing.T) {
	p, problems := logic.LoadBytes([]byte(`{"format": "webspace-logic/1", "interactables": {"button": {"at": [0,0,0]}}}`),
		[]byte(`{"format": "webspace-rules/1", "vars": {"presses": 0}, "saved": ["presses"],
		  "rules": [{"when": "interact", "target": "button", "do": [{"add": "presses"}]}]}`), nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	mem := store.NewMemory()
	reg := saved.New(saved.Config{Open: func() (store.Store, error) { return keepOpen{mem}, nil }})
	m := newManager(t, Options{Saved: reg, Logic: func(string) (*logic.Program, []string) { return p, nil },
		Throwaway: func(space string) bool { return space == "/plaza" }})
	a := newLogicFake(t, "a")
	ra, _ := join(t, m, plaza, a)
	a.nextState(func(protogo.LogicState) bool { return true })
	moveTo(ra, a, 1, [3]float64{0, 1, 0})
	ra.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "button"})
	if st := a.nextState(func(s protogo.LogicState) bool { return value(s.Vars, "presses") != "" }); value(st.Vars, "presses") != "1" {
		t.Fatalf("got %+v", st.Vars)
	}
	waitFor(t, func() bool {
		d := m.Details()
		return len(d) == 1 && strings.HasPrefix(d[0].Logic, "on, a draft")
	})
	m.Close()
	if raw, _ := mem.Get(saved.RoomPrefix("/plaza") + "presses"); raw != nil {
		t.Fatalf("a draft stored %q", raw)
	}
}
