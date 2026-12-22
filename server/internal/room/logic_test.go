package room

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// demoLogic loads the engine's demo space (a button, a zone, a quiz) for
// every room.
func demoLogic(t *testing.T) Options {
	t.Helper()
	dir := filepath.Join("..", "logic", "testdata", "demo")
	pub, err := os.ReadFile(filepath.Join(dir, "logic.json"))
	if err != nil {
		t.Fatal(err)
	}
	rules, err := os.ReadFile(filepath.Join(dir, "logic", "rules.json"))
	if err != nil {
		t.Fatal(err)
	}
	p, problems := logic.LoadBytes(pub, rules, nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	return Options{Logic: func(string) (*logic.Program, []string) { return p, nil }}
}

func newLogicFake(t *testing.T, key string) *fake {
	f := newFake(t, key)
	f.Protocol = LogicProtocol
	return f
}

// moveTo puts f's avatar at pos (metres) at once.
func moveTo(r *Room, f *fake, seq uint32, pos [3]float64) {
	r.Input(f.Client, protogo.Input{Seq: seq, State: protogo.Avatar{
		Pos: protogo.QuantizePos(pos, plaza.Bounds), Flags: FlagTeleport}})
}

// nextState returns the next LogicState that passes ok.
func (f *fake) nextState(ok func(protogo.LogicState) bool) protogo.LogicState {
	f.t.Helper()
	for {
		st, good := protogo.ReadLogicState(f.next(wsproto.MessageLogicState))
		if !good {
			f.t.Fatal("bad LogicState")
		}
		if ok(st) {
			return st
		}
	}
}

// frames collects everything f gets for d.
func (f *fake) frames(d time.Duration) []*wsproto.Envelope {
	var out []*wsproto.Envelope
	deadline := time.After(d)
	for {
		select {
		case frame := <-f.Out():
			env, err := protogo.Decode(frame)
			if err != nil {
				f.t.Fatal(err)
			}
			out = append(out, env)
		case <-deadline:
			return out
		}
	}
}

func value(vs []protogo.LogicValue, name string) string {
	for _, v := range vs {
		if v.Name == name {
			return v.JSON
		}
	}
	return ""
}

func machine(st protogo.LogicState, name string) string {
	for _, m := range st.Machines {
		if m.Name == name {
			return m.State
		}
	}
	return ""
}

func TestLogicFullStateDeltasAndOldClients(t *testing.T) {
	m := newManager(t, demoLogic(t))
	a, old := newLogicFake(t, "a"), newFake(t, "old")
	old.Protocol = LogicProtocol - 1
	r, wa := join(t, m, plaza, a)
	if wa.Protocol != LogicProtocol {
		t.Fatalf("welcome protocol %d", wa.Protocol)
	}
	full := a.nextState(func(protogo.LogicState) bool { return true })
	if !full.Full || value(full.Vars, "presses") != "0" || value(full.Vars, "flow") != "true" ||
		machine(full, "game") != "idle" || len(full.Lights) != 1 || full.Lights[0].On {
		t.Fatalf("first state %+v", full)
	}
	join(t, m, plaza, old)

	moveTo(r, a, 1, [3]float64{3, 1, 0.5})
	r.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "button"})
	st := a.nextState(func(s protogo.LogicState) bool { return value(s.Vars, "presses") != "" })
	if st.Full || value(st.Vars, "presses") != "1" || value(st.Vars, "flow") != "false" {
		t.Fatalf("delta %+v", st)
	}
	ef, _ := protogo.ReadLogicEffect(a.next(wsproto.MessageLogicEffect))
	for ef.Kind != wsproto.LogicEffectKindToast {
		ef, _ = protogo.ReadLogicEffect(a.next(wsproto.MessageLogicEffect))
	}
	if ef.Text != "name-a pressed the button (1)" {
		t.Fatalf("toast %+v", ef)
	}

	// A late joiner starts from everything so far, in one message.
	late := newLogicFake(t, "late")
	join(t, m, plaza, late)
	lf := late.nextState(func(protogo.LogicState) bool { return true })
	if !lf.Full || value(lf.Vars, "presses") != "1" || value(lf.Vars, "visitors") != `["name-a","name-old","name-late"]` {
		t.Fatalf("late full %+v", lf)
	}
	if len(lf.Lights) != 1 || !lf.Lights[0].On {
		t.Fatalf("late lights %+v", lf.Lights)
	}
	for _, th := range lf.Things {
		if th.Name == "water" && th.Visible {
			t.Fatal("late sees water flowing")
		}
	}

	// The v2 client saw the room, never a logic message.
	for _, env := range old.frames(100 * time.Millisecond) {
		switch env.MessageType() {
		case wsproto.MessageLogicState, wsproto.MessageLogicEffect:
			t.Fatalf("old client got %s", wsproto.EnumNamesMessage[env.MessageType()])
		}
	}
	waitFor(t, func() bool {
		d := m.Details()
		return len(d) == 1 && d[0].Logic == "on"
	})
}

func TestLogicZonesComeFromPositions(t *testing.T) {
	m := newManager(t, demoLogic(t))
	a := newLogicFake(t, "a")
	r, _ := join(t, m, plaza, a)
	a.nextState(func(protogo.LogicState) bool { return true })
	moveTo(r, a, 1, [3]float64{5, 1, 5})

	// A zone is not something to press: claiming it is refused.
	r.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "pad"})
	if code, msg, _ := protogo.ReadError(a.next(wsproto.MessageError)); code != wsproto.ErrorCodeNotAllowed || msg != "not allowed" {
		t.Fatalf("error %v %q", code, msg)
	}
	// So is a button out of reach (3 m away, range 2 m).
	time.Sleep(time.Second) // errors are told once a second
	moveTo(r, a, 2, [3]float64{0, 1, 0})
	a.nextState(func(s protogo.LogicState) bool { return machine(s, "game") == "asking" }) // walking in counts
	r.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "button"})
	if code, msg, _ := protogo.ReadError(a.next(wsproto.MessageError)); code != wsproto.ErrorCodeNotAllowed || msg != "too far away" {
		t.Fatalf("error %v %q", code, msg)
	}
}

func TestLogicPrivateVarsNeverSent(t *testing.T) {
	m := newManager(t, demoLogic(t))
	a, b := newLogicFake(t, "a"), newLogicFake(t, "b")
	r, _ := join(t, m, plaza, a)
	join(t, m, plaza, b)
	moveTo(r, a, 1, [3]float64{0, 1, 0})
	moveTo(r, b, 1, [3]float64{0.5, 1, 0})
	// Each answers on their own pane; the reveal scores the right one.
	time.Sleep(50 * time.Millisecond)
	r.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindPaneButton, Target: "answers", Button: "choice", Value: "b"})
	r.Logic(b.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindPaneButton, Target: "answers", Button: "choice", Value: "a"})

	check := func(f *fake) (sawScore bool) {
		for _, env := range f.frames(300 * time.Millisecond) {
			if env.MessageType() != wsproto.MessageLogicState {
				continue
			}
			st, _ := protogo.ReadLogicState(env)
			if value(st.Vars, "secret") != "" {
				t.Fatalf("%s got a private var", f.Key)
			}
			for _, p := range st.Players {
				if value(p.Vars, "answer") != "" {
					t.Fatalf("%s got a private player var", f.Key)
				}
				if value(p.Vars, "score") == "100" {
					sawScore = true
				}
			}
			for _, p := range st.Panes {
				if p.Personal && p.Name != "answers" {
					t.Fatalf("%s got pane %q as personal", f.Key, p.Name)
				}
			}
		}
		return sawScore
	}
	if !check(a) || !check(b) {
		t.Fatal("nobody saw the score")
	}
}

func TestLogicInputFloodIsLimited(t *testing.T) {
	m := newManager(t, demoLogic(t))
	a := newLogicFake(t, "a")
	r, _ := join(t, m, plaza, a)
	moveTo(r, a, 1, [3]float64{3, 1, 0})
	for range 200 {
		r.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "button"})
	}
	if reason, _, ok := protogo.ReadKick(a.next(wsproto.MessageKick)); !ok || reason != wsproto.KickReasonRateLimited {
		t.Fatalf("kick %v", reason)
	}
}

func TestLogicOffWhenFilesHaveProblems(t *testing.T) {
	m := newManager(t, Options{Logic: func(string) (*logic.Program, []string) {
		return nil, []string{"logic/rules.json: bad"}
	}})
	a := newLogicFake(t, "a")
	join(t, m, plaza, a)
	waitFor(t, func() bool {
		d := m.Details()
		return len(d) == 1 && strings.HasPrefix(d[0].Logic, "off: ")
	})
	for _, env := range a.frames(50 * time.Millisecond) {
		if env.MessageType() == wsproto.MessageLogicState {
			t.Fatal("logic state from a room without logic")
		}
	}
}

func TestLogicDebugHasPrivateStateAndEvents(t *testing.T) {
	m := newManager(t, demoLogic(t))
	a := newLogicFake(t, "a")
	r, _ := join(t, m, plaza, a)
	d, ok := m.LogicDebug(plaza.Path, r.instance)
	if !ok || !d.Running || d.Status != "on" {
		t.Fatalf("debug %+v %v", d, ok)
	}
	vars, _ := d.State["vars"].(map[string]expr.Value)
	if _, has := vars["secret"]; !has {
		t.Fatalf("private var missing: %v", d.State)
	}
	if len(d.Events) == 0 || len(d.Events) > DebugEvents {
		t.Fatalf("events %v", d.Events)
	}
	if _, ok := m.LogicDebug(plaza.Path, 99); ok {
		t.Fatal("found a room that does not exist")
	}
}

// TestLogicPlayerRole: rules read player.role from the room's roles
// (wsd.toml and the admin page), 0.4.0 M21.3.
func TestLogicPlayerRole(t *testing.T) {
	p, problems := logic.LoadBytes([]byte(`{"format": "webspace-logic/1"}`), []byte(`{"format": "webspace-rules/1",
	  "player_vars": {"role_seen": ""},
	  "rules": [{"when": "player.join", "do": [{"set_player": "role_seen", "to": "player.role"}]}]}`), nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	m := newManager(t, Options{Logic: func(string) (*logic.Program, []string) { return p, nil },
		Roles: rolesOf(map[string]Role{"boss": RoleOwner})})
	boss, x := newLogicFake(t, "boss"), newLogicFake(t, "x")
	join(t, m, plaza, boss)
	join(t, m, plaza, x)
	roles := map[uint32]string{}
	x.nextState(func(st protogo.LogicState) bool {
		for _, pl := range st.Players {
			roles[pl.ID] = value(pl.Vars, "role_seen")
		}
		return len(roles) == 2
	})
	if roles[boss.id] != `"owner"` || roles[x.id] != `"none"` {
		t.Fatalf("roles seen %v", roles)
	}
}
