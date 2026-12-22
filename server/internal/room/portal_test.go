package room

import (
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// Closed portals (v0.3 M16) reach version 4 apps only; version 3 apps keep
// getting the rest of the logic as before.
func TestPortalStatesOnlyForVersion4(t *testing.T) {
	pub := `{"format": "webspace-logic/1", "interactables": {"lever": {"at": [0,0,0]}},
		"portals": {"farm": {"node": "farm_gate"}}}`
	rules := `{"format": "webspace-rules/1", "rules": [{"when": "interact", "do": [{"portal_state": "farm", "active": false}]}]}`
	p, problems := logic.LoadBytes([]byte(pub), []byte(rules), nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	m := newManager(t, Options{Logic: func(string) (*logic.Program, []string) { return p, nil }})
	a, old := newLogicFake(t, "a"), newLogicFake(t, "old")
	a.Protocol = PortalProtocol
	r, wa := join(t, m, plaza, a)
	if wa.Protocol != PortalProtocol {
		t.Fatalf("welcome protocol %d", wa.Protocol)
	}
	full := a.nextState(func(protogo.LogicState) bool { return true })
	if len(full.Portals) != 1 || full.Portals[0].Name != "farm" || !full.Portals[0].Active {
		t.Fatalf("version 4 full state portals %+v", full.Portals)
	}
	_, wo := join(t, m, plaza, old)
	if wo.Protocol != LogicProtocol {
		t.Fatalf("old welcome protocol %d", wo.Protocol)
	}
	if of := old.nextState(func(protogo.LogicState) bool { return true }); len(of.Portals) != 0 {
		t.Fatalf("version 3 full state has portals %+v", of.Portals)
	}

	moveTo(r, a, 1, [3]float64{0, 1, 0})
	r.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "lever"})
	st := a.nextState(func(s protogo.LogicState) bool { return len(s.Portals) > 0 })
	if st.Portals[0].Active {
		t.Fatalf("portal still open %+v", st.Portals)
	}
	for _, env := range old.frames(300 * time.Millisecond) {
		if env.MessageType() == wsproto.MessageLogicState {
			s, _ := protogo.ReadLogicState(env)
			t.Fatalf("version 3 app got a state with only portals in it: %+v", s)
		}
	}
}
