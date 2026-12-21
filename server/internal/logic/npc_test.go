package logic

import (
	"encoding/json"
	"math"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// A square courtyard with a wall in the middle: the nav graph goes round
// it (0 -> 1 -> 2), never straight across from 0 to 2.
const npcPublic = `{"format": "webspace-logic/1",
  "npcs": {
    "mabel": {"name": "Mabel", "avatar": "builtin:farmer", "at": [0, 0, 0], "prompt": "Talk", "notice": 3},
    "hen": {"model": "models/hen.glb", "at": [10, 0, 10], "speed": 2}
  },
  "nav": {"points": [[0, 0, 0], [0, 0, 10], [10, 0, 10]], "links": [[0, 1], [1, 2]]}}`

const npcRules = `"vars": {"arrived": 0, "near": 0, "far": 0, "talks": 0},
  "rules": [
    {"when": "npc.arrived", "npc": "mabel", "do": [{"add": "arrived"}, {"npc_say": "mabel", "text": "Here at {{npc_at('mabel')[2]}}"}]},
    {"when": "npc.near", "npc": "mabel", "do": [{"add": "near"}, {"npc_gesture": "mabel", "name": "wave"}, {"npc_face": "mabel"}]},
    {"when": "npc.far", "npc": "mabel", "do": [{"add": "far"}]},
    {"when": "interact", "target": "mabel", "do": [{"add": "talks"}]},
    {"when": "emit", "name": "go", "do": [{"npc_go": "mabel", "to": [10, 0, 10]}]},
    {"when": "emit", "name": "lead", "do": [{"npc_lead": "mabel", "to": [10, 0, 10], "who": "event.value"}]},
    {"when": "emit", "name": "follow", "do": [{"npc_follow": "hen", "who": "event.value", "gap": 1}]},
    {"when": "emit", "name": "wander", "do": [{"npc_wander": "hen", "radius": 3}]},
    {"when": "emit", "name": "stop", "do": [{"npc_stop": "hen"}, {"npc_hide": "hen"}]},
    {"when": "emit", "name": "back", "do": [{"npc_show": "hen"}, {"npc_teleport": "hen", "to": [5, 0, "event.value"], "yaw": 90}]},
    {"when": "emit", "name": "dress", "do": [{"npc_avatar": "mabel", "avatar": "builtin:cy"}]},
    {"when": "emit", "name": "wave", "do": [{"npc_gesture": "mabel", "name": "wave"}, {"npc_face": "mabel", "yaw": "event.value"}]}
  ]`

func npcEngine(t *testing.T) *Engine {
	t.Helper()
	p, problems := LoadBytes([]byte(npcPublic), []byte(rulesJSON(npcRules)), nil)
	if len(problems) > 0 {
		t.Fatal(strings.Join(problems, "\n"))
	}
	if p.NavPoints() != 3 || !strings.Contains(p.Summary(), "2 npcs") {
		t.Fatalf("nav %d, summary %q", p.NavPoints(), p.Summary())
	}
	e := NewEngine(p, Options{Seed: 3})
	e.Start(0)
	return e
}

// run ticks the engine at 20 Hz for d.
func run(e *Engine, d time.Duration) {
	end := e.now + d
	for e.now < end {
		e.Tick(e.now + 50*time.Millisecond)
	}
}

func emit(e *Engine, name string, v any) {
	e.queue = append(e.queue, event{kind: "emit", name: name, value: mustValue(v)})
	e.drain()
}

func mustValue(v any) expr.Value {
	if v == nil {
		return expr.NullValue()
	}
	return expr.NumValue(v.(float64))
}

func npcAt(t *testing.T, e *Engine, name string) [3]float64 {
	t.Helper()
	pos, ok := e.npcPos(name)
	if !ok {
		t.Fatalf("no npc %s", name)
	}
	return roundVec(pos)
}

func TestNpcWalksTheNavGraphAndArrives(t *testing.T) {
	e := npcEngine(t)
	full := e.Full(0).Npcs
	if full["mabel"].Pos != [3]float64{} || !full["mabel"].Visible || full["hen"].Pos != [3]float64{10, 0, 10} {
		t.Fatalf("starting npcs %+v", full)
	}
	e.TakeChanges()
	emit(e, "go", nil)
	ch := e.TakeChanges()
	m := ch.Npcs["mabel"]
	// Round the wall, not across it.
	if len(m.Route) != 2 || m.Route[0] != [3]float64{0, 0, 10} || m.Route[1] != [3]float64{10, 0, 10} {
		t.Fatalf("route %v", m.Route)
	}
	if m.Speed != contract.DefaultNpcSpeed || m.RouteStartMs != 0 {
		t.Fatalf("speed %g start %d", m.Speed, m.RouteStartMs)
	}
	run(e, 5*time.Second)
	if got := npcAt(t, e, "mabel"); got != [3]float64{0, 0, 7} {
		t.Fatalf("after 5 s at %v, want [0 0 7]", got)
	}
	if e.TakeChanges() != nil {
		t.Fatal("nothing goes out while it walks")
	}
	run(e, 10*time.Second)
	if got := e.vars[e.p.varIndex["arrived"]]; got.String() != "1" {
		t.Fatalf("arrived %s", got)
	}
	st := e.npcs["mabel"].st
	if st.Pos != [3]float64{10, 0, 10} || st.Yaw != -90 || len(st.Route) != 0 {
		t.Fatalf("standing %+v", st)
	}
	if st.Say != "Here at 10" {
		t.Fatalf("say %q", st.Say)
	}
}

func TestNpcStopsForSomeoneInTheWay(t *testing.T) {
	e := npcEngine(t)
	e.Join(1, "k1", "ada")
	e.Move(1, [3]float64{0, 0, 4})
	emit(e, "go", nil)
	run(e, 5*time.Second)
	x := e.npcs["mabel"]
	if !x.held || x.walking() {
		t.Fatal("a visitor in the way stops it")
	}
	at := npcAt(t, e, "mabel")
	if at[2] < 2.7 || at[2] > 3.4 {
		t.Fatalf("stopped at %v, want a polite gap before z=4", at)
	}
	e.Move(1, [3]float64{3, 0, 4})
	run(e, 200*time.Millisecond)
	if x.held || !x.walking() || len(x.st.Route) != 2 {
		t.Fatalf("walks on once clear: held %v route %v", x.held, x.st.Route)
	}
	if busy, _ := e.NpcBusy("mabel"); !busy {
		t.Fatal("busy while walking")
	}
}

func TestNpcNearFarAndInteract(t *testing.T) {
	e := npcEngine(t)
	e.Join(1, "k1", "ada")
	e.Move(1, [3]float64{0, 0, 5})
	run(e, 200*time.Millisecond)
	if err := e.Interact(1, "mabel", -1); err == nil {
		t.Fatal("too far to talk")
	}
	e.Move(1, [3]float64{0, 0, 2})
	run(e, 200*time.Millisecond)
	if e.vars[e.p.varIndex["near"]].String() != "1" {
		t.Fatal("npc.near")
	}
	st := e.npcs["mabel"].st
	if st.Gesture != "wave" || st.Yaw != 180 {
		t.Fatalf("waves and turns to the visitor: %+v", st)
	}
	if err := e.Interact(1, "mabel", -1); err != nil {
		t.Fatal(err)
	}
	if err := e.Interact(1, "hen", -1); err == nil {
		t.Fatal("an NPC without a prompt is no interact target")
	}
	e.Move(1, [3]float64{0, 0, 3.5})
	run(e, 200*time.Millisecond)
	if e.vars[e.p.varIndex["far"]].String() != "0" {
		t.Fatal("no npc.far within the notice gap")
	}
	e.Move(1, [3]float64{0, 0, 9})
	run(e, 200*time.Millisecond)
	if e.vars[e.p.varIndex["far"]].String() != "1" || e.vars[e.p.varIndex["talks"]].String() != "1" {
		t.Fatal("npc.far")
	}
}

func TestNpcLeadWaitsForItsPlayer(t *testing.T) {
	e := npcEngine(t)
	e.Join(1, "k1", "ada")
	e.Move(1, [3]float64{1, 0, -1})
	emit(e, "lead", 1.0)
	run(e, 6*time.Second)
	x := e.npcs["mabel"]
	if !x.held {
		t.Fatalf("waits when ada falls behind (at %v)", npcAt(t, e, "mabel"))
	}
	e.Move(1, [3]float64{1, 0, 7})
	run(e, 200*time.Millisecond)
	if x.held {
		t.Fatal("walks on when ada catches up")
	}
	e.Move(1, [3]float64{4, 0, 10})
	run(e, 4*time.Second)
	e.Move(1, [3]float64{9, 0, 9})
	run(e, 15*time.Second)
	if e.vars[e.p.varIndex["arrived"]].String() != "1" || x.mode != npcIdle {
		t.Fatalf("arrived %s mode %s", e.vars[e.p.varIndex["arrived"]], x.mode)
	}
}

func TestNpcFollowsWanderStopsAndHides(t *testing.T) {
	e := npcEngine(t)
	e.Join(1, "k1", "ada")
	e.Move(1, [3]float64{0, 0, 10})
	emit(e, "follow", 1.0)
	run(e, 8*time.Second)
	if d := flat(npcAt(t, e, "hen"), [3]float64{0, 0, 10}); math.Abs(d-1) > 0.3 {
		t.Fatalf("follows to a 1 m gap, is %g away", d)
	}
	e.Leave(1)
	run(e, 200*time.Millisecond)
	if e.npcs["hen"].mode != npcIdle {
		t.Fatal("stops following someone who left")
	}
	home := npcAt(t, e, "hen")
	emit(e, "wander", nil)
	for range 20 {
		run(e, time.Second)
		if d := flat(npcAt(t, e, "hen"), home); d > 3.01 {
			t.Fatalf("wandered %g m from home", d)
		}
	}
	emit(e, "stop", nil)
	if x := e.npcs["hen"]; x.st.Visible || x.busy() || x.mode != npcIdle {
		t.Fatalf("hidden and still: %+v", x.st)
	}
	if _, err := json.Marshal(e.Full(0)); err != nil {
		t.Fatal(err)
	}
}

func TestNpcShowTeleportAvatarAndQuietRepeats(t *testing.T) {
	e := npcEngine(t)
	emit(e, "stop", nil)
	e.TakeChanges()
	emit(e, "back", 7.0)
	hen := e.npcs["hen"].st
	if !hen.Visible || hen.Pos != [3]float64{5, 0, 7} || hen.Yaw != 90 {
		t.Fatalf("shown at the teleport: %+v", hen)
	}
	emit(e, "dress", nil)
	if e.npcs["mabel"].st.Avatar != "builtin:cy" {
		t.Fatal("npc_avatar changes the avatar")
	}
	changed := func() int {
		if ch := e.TakeChanges(); ch != nil {
			return len(ch.Npcs)
		}
		return 0
	}
	emit(e, "wave", 90.0)
	if n := changed(); n != 2 {
		t.Fatalf("hen and mabel changed, not %d", n)
	}
	run(e, 500*time.Millisecond)
	emit(e, "wave", 92.0) // the same wave still playing, a 2 degree turn
	if n := changed(); n != 0 {
		t.Fatalf("nothing new to send, not %d", n)
	}
	run(e, GestureHold)
	emit(e, "wave", 92.0)
	if n := changed(); n != 1 {
		t.Fatal("a wave after the last one ended plays again")
	}
}

func TestNpcProblems(t *testing.T) {
	pub := func(npcs, nav string) string {
		s := `{"format": "webspace-logic/1", "npcs": {` + npcs + `}`
		if nav != "" {
			s += `, "nav": ` + nav
		}
		return s + "}"
	}
	cases := []struct{ public, rules, want string }{
		{pub(`"a": {"at": [0,0,0], "avatar": "http://x/a.vrm"}`, ""), "", "must be a relative path"},
		{pub(`"a": {"at": [0,0,0], "avatar": "builtin:Big Hat"}`, ""), "", "must be builtin:<id>"},
		{pub(`"a": {"at": [0,0,0], "model": "hen.vrm"}`, ""), "", "must be a .glb file"},
		{pub(`"a": {"at": [0,0,0], "avatar": "a.vrm", "model": "b.glb"}`, ""), "", "not both"},
		{pub(`"a": {"at": [0,0,0], "speed": 9}`, ""), "", "speed must be 0 to 6"},
		{pub(`"a": {"at": [0,0,0]}`, `{"points": [[0,0,0]], "links": [[0, 2]]}`), "", "links[0] must join"},
		{pub(`"a": {"at": [0,0,0]}`, `"nav.json"`), "", "must be a .json file in logic/"},
		{pub(`"a": {"at": [0,0,0]}`, `"logic/nav.json"`), "", "logic/nav.json: file not found"},
		{pub(`"a": {"at": [0,0,0]}`, ""), `"rules": [{"when": "room.start", "do": [{"npc_go": "b", "to": [0,0,0]}]}]`,
			`npc_go "b" is not an NPC`},
		{pub(`"a": {"at": [0,0,0]}`, ""), `"rules": [{"when": "room.start", "do": [{"npc_gesture": "a", "name": "dab"}]}]`,
			`"dab" is not a gesture`},
		{pub(`"a": {"at": [0,0,0]}`, ""), `"rules": [{"when": "room.start", "do": [{"npc_follow": "a"}]}]`,
			`has no player here`},
		{pub(`"a": {"at": [0,0,0]}`, ""), `"rules": [{"when": "room.start", "do": [{"npc_face": "a", "yaw": 3, "to": [0,0,0]}]}]`,
			`takes one of who, to or yaw`},
		{pub(`"a": {"at": [0,0,0]}`, ""), `"rules": [{"when": "npc.near", "npc": "b", "do": [{"npc_stop": "a"}]}]`,
			`.npc "b" is not an NPC`},
		{pub(`"a": {"at": [0,0,0]}`, ""), `"rules": [{"when": "interact", "target": "a", "do": [{"npc_stop": "a"}]}]`,
			`not an interactable, a set or an NPC with a prompt`},
	}
	for _, c := range cases {
		var rules []byte
		if c.rules != "" {
			rules = []byte(rulesJSON(c.rules))
		}
		_, problems := LoadBytes([]byte(c.public), rules, nil)
		if !strings.Contains(strings.Join(problems, "\n"), c.want) {
			t.Errorf("%s %s: want %q in %v", c.public, c.rules, c.want, problems)
		}
	}
	// A nav file under logic/ loads.
	p, problems := LoadBytes([]byte(pub(`"a": {"at": [0,0,0]}`, `"logic/nav.json"`)), nil,
		map[string][]byte{"logic/nav.json": []byte(`{"points": [[0,0,0], [1,0,0]], "links": [[0, 1]]}`)})
	if len(problems) > 0 || p.NavPoints() != 2 {
		t.Fatalf("nav file: %v", problems)
	}
}

func TestWalkAtAndHeading(t *testing.T) {
	pos, yaw, passed, done := walkAt([3]float64{0, 0, 0}, 0, [][3]float64{{0, 0, -2}, {2, 0, -2}}, 1, 3*time.Second)
	if roundVec(pos) != [3]float64{1, 0, -2} || yaw != -90 || passed != 1 || done {
		t.Fatalf("at %v yaw %g passed %d done %v", pos, yaw, passed, done)
	}
	if h := heading([3]float64{0, 0, 0}, [3]float64{0, 0, -1}); h != 0 {
		t.Fatalf("towards -Z is 0, got %g", h)
	}
	if h := heading([3]float64{0, 0, 0}, [3]float64{1, 0, 0}); h != -90 {
		t.Fatalf("towards +X is -90, got %g", h)
	}
}

func TestDialoguePanesNameAnNpc(t *testing.T) {
	pub := `{"format": "webspace-logic/1", "npcs": {"pip": {"at": [0, 0, 0]}},
	  "panes": {"talk": {"style": "dialogue", "npc": "pip"}, "bad": {"style": "chat", "npc": "nobody"}}}`
	_, problems := LoadBytes([]byte(pub), []byte(rulesJSON(`"rules": []`)), nil)
	all := strings.Join(problems, "\n")
	if strings.Contains(all, "panes.talk") || !strings.Contains(all, `panes.bad.style "chat"`) ||
		!strings.Contains(all, `panes.bad.npc "nobody"`) {
		t.Fatal(all)
	}
}
