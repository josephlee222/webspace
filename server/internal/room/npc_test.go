package room

import (
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// NPCs (v0.3 M17) reach version 4 apps as routes: one LogicState when an
// NPC sets off, none while it walks; version 3 apps never see them.
func TestNpcRoutesGoOutOnceForVersion4(t *testing.T) {
	pub := `{"format": "webspace-logic/1", "interactables": {"bell": {"at": [0,0,0]}},
		"npcs": {"pip": {"at": [0, 0, 0], "avatar": "builtin:bo"}}}`
	rules := `{"format": "webspace-rules/1", "rules": [{"when": "interact", "do": [{"npc_go": "pip", "to": [0, 0, -20]}]}]}`
	p, problems := logic.LoadBytes([]byte(pub), []byte(rules), nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	m := newManager(t, Options{Logic: func(string) (*logic.Program, []string) { return p, nil }})
	a, old := newLogicFake(t, "a"), newLogicFake(t, "old")
	a.Protocol = PortalProtocol
	r, wa := join(t, m, plaza, a)
	full := a.nextState(func(protogo.LogicState) bool { return true })
	if len(full.Npcs) != 1 || full.Npcs[0].Name != "pip" || !full.Npcs[0].Visible || len(full.Npcs[0].Route) != 0 {
		t.Fatalf("version 4 full state npcs %+v", full.Npcs)
	}
	join(t, m, plaza, old)
	if of := old.nextState(func(protogo.LogicState) bool { return true }); len(of.Npcs) != 0 {
		t.Fatalf("version 3 full state has npcs %+v", of.Npcs)
	}
	moveTo(r, a, 1, [3]float64{0, 1, 0})
	r.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "bell"})
	st := a.nextState(func(s protogo.LogicState) bool { return len(s.Npcs) > 0 })
	pip := st.Npcs[0]
	if len(pip.Route) != 1 || pip.Route[0] != [3]float32{0, 0, -20} || pip.Speed != float32(contract.DefaultNpcSpeed) {
		t.Fatalf("route %+v", pip)
	}
	if lo, hi := uint64(wa.ServerTimeUS), uint64(time.Now().UnixMicro()); pip.RouteStartUS < lo-5_000_000 || pip.RouteStartUS > hi {
		t.Fatalf("route start %d is not on the server clock (%d..%d)", pip.RouteStartUS, lo, hi)
	}
	for _, env := range a.frames(300 * time.Millisecond) {
		if env.MessageType() == wsproto.MessageLogicState {
			s, _ := protogo.ReadLogicState(env)
			if len(s.Npcs) > 0 {
				t.Fatalf("an NPC went out again while walking: %+v", s.Npcs)
			}
		}
	}
	for _, env := range old.frames(100 * time.Millisecond) {
		if env.MessageType() == wsproto.MessageLogicState {
			s, _ := protogo.ReadLogicState(env)
			t.Fatalf("version 3 app got a state with only an NPC in it: %+v", s)
		}
	}
}
