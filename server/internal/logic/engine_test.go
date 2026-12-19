package logic

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

const testPublic = `{"format": "webspace-logic/1",
  "things": {"door": {"nodes": ["Door"]}},
  "lights": {"lamp": {"nodes": ["Lamp"]}},
  "zones": {"pad": {"box": [[0,0,0],[2,2,2]]}, "hall": {"box": [[-10,-1,-10],[10,5,10]]}},
  "interactables": {"button": {"at": [0,0,0]}},
  "panes": {"board": {}},
  "sounds": {"ding": {"file": "ding.ogg"}}}`

func load(t *testing.T, rules string) *Program {
	t.Helper()
	p, problems := LoadBytes([]byte(testPublic), []byte(rules), nil)
	if len(problems) > 0 {
		t.Fatalf("problems: %s", strings.Join(problems, "\n"))
	}
	return p
}

func rulesJSON(body string) string {
	return `{"format": "webspace-rules/1", ` + body + `}`
}

func newTest(t *testing.T, body string) *Engine {
	t.Helper()
	e := NewEngine(load(t, rulesJSON(body)), Options{Seed: 7})
	e.Start(0)
	return e
}

func varOf(t *testing.T, e *Engine, name string) string {
	t.Helper()
	v, err := (&scope{e: e, ev: &event{}}).Lookup([]string{name})
	if err != nil {
		t.Fatal(err)
	}
	b, _ := v.MarshalJSON()
	return string(b)
}

func TestLoadProblems(t *testing.T) {
	cases := map[string]string{
		`"rules": [{"when": "explode", "do": [{"set": "x", "to": 1}]}]`:                                   `.when "explode" is not an event`,
		`"vars": {"x": 0}, "rules": [{"when": "interact", "zone": "pad", "do": [{"add": "x"}]}]`:          `"zone" does not apply to interact`,
		`"vars": {"x": 0}, "rules": [{"when": "interact", "target": "nope", "do": [{"add": "x"}]}]`:       `not an interactable`,
		`"rules": [{"when": "room.start", "do": [{"set": "nope", "to": 1}]}]`:                             `set "nope" is not a variable`,
		`"vars": {"x": 0}, "rules": [{"when": "room.start", "do": [{"set": "x", "to": "y + 1"}]}]`:        `"y" is not a variable`,
		`"vars": {"x": 0}, "rules": [{"when": "room.start", "do": [{"set": "x", "to": "player.score"}]}]`: `no current player`,
		`"vars": {"x": 0}, "rules": [{"when": "room.start", "do": [{"set": "x"}]}]`:                       `set needs "to"`,
		`"vars": {"x": 0}, "rules": [{"when": "room.start", "do": [{"set": "x", "to": 1, "by": 2}]}]`:     `set does not take "by"`,
		`"vars": {"x": 0}, "rules": [{"when": "room.start", "do": [{"set": "x", "to": 1, "add": "x"}]}]`:  `has two actions`,
		`"vars": {"x": 0}, "rules": [{"when": "room.start", "do": [{"jump": 1}]}]`:                        `no action`,
		`"vars": {"event": 0}`:        `reserved word`,
		`"vars": {"x y": 0}`:          `must be letters`,
		`"vars": {"x": null}`:         `starting value`,
		`"player_vars": {"name": ""}`: `clashes with player.name`,
		`"machines": {"m": {"initial": "z", "states": {"a": {}}}}`:                                                           `initial "z" is not one of its states`,
		`"machines": {"m": {"initial": "a", "states": {"a": {}}}}, "rules": [{"when": "room.start", "do": [{"goto": "b"}]}]`: `goto "b" is not a state of m`,
		`"rules": [{"when": "room.start", "do": [{"start_timer": "t", "seconds": 1}]}]`:                                      `start_timer "t" is not in timers`,
		`"rules": [{"when": "room.start", "do": [{"emit": "nobody"}]}]`:                                                      `not an event some rule listens for`,
		`"rules": [{"when": "room.start", "do": [{"light": "lamp", "color": "red"}]}]`:                                       `must be #rrggbb`,
		`"rules": [{"when": "room.start", "do": [{"portal": "ftp://x"}]}]`:                                                   `must be relative, https: or webspace:`,
		`"rules": [{"when": "room.start", "do": [{"teleport": "spawn"}]}]`:                                                   `teleport has no player here`,
		`"vars": {"x": 0}, "rules": [{"when": "room.start", "if": "x ==", "do": [{"add": "x"}]}]`:                            `unexpected end`,
		`"vars": {"x": 0}, "rules": [{"when": "room.start", "do": [{"toast": "{{x"}]}]`:                                      `not closed`,
		`"data": {"q": "../secret.json"}`:                                                                                    `must be a .json file name`,
		`"data": {"q": "missing.json"}`:                                                                                      `logic/missing.json`,
		`"bogus": 1`:                                                                                                         `unknown field "bogus"`,
	}
	for body, want := range cases {
		_, problems := LoadBytes([]byte(testPublic), []byte(rulesJSON(body)), nil)
		if !strings.Contains(strings.Join(problems, "\n"), want) {
			t.Errorf("%s\n  problems %q\n  want %q", body, problems, want)
		}
	}
	// 33 actions in one rule.
	acts := strings.Repeat(`{"add": "x"},`, 33)
	_, problems := LoadBytes([]byte(testPublic), []byte(rulesJSON(`"vars": {"x": 0}, "rules": [{"when": "room.start", "do": [`+acts[:len(acts)-1]+`]}]`)), nil)
	if !strings.Contains(strings.Join(problems, "\n"), "33 actions, more than 32") {
		t.Errorf("33 actions: %q", problems)
	}
	// Rules without a public file.
	_, problems = LoadBytes(nil, []byte(rulesJSON(``)), nil)
	if !strings.Contains(strings.Join(problems, "\n"), `has no "logic" file`) {
		t.Errorf("rules without logic.json: %q", problems)
	}
}

func TestPublicProblems(t *testing.T) {
	cases := map[string]string{
		`"things": {"a": {"nodes": []}}`:                       `things.a.nodes is empty`,
		`"zones": {"z": {"box": [[1,0,0],[0,1,1]]}}`:           `min must be below max`,
		`"interactables": {"i": {"at": [0,0,0], "range": 50}}`: `range must be 0 to 10`,
		`"sounds": {"s": {"file": "logic/x.ogg"}}`:             `server-only logic/ folder`,
		`"sounds": {"s": {"file": "../x.ogg"}}`:                `leaves the space folder`,
		`"sounds": {"s": {"file": "https://x/y.ogg"}}`:         `relative path`,
		`"lights": {"l": {"nodes": ["L"], "color": "#12345"}}`: `must be #rrggbb`,
		`"panes": {"p q": {}}`:                                 `must be letters`,
	}
	for body, want := range cases {
		_, problems := LoadBytes([]byte(`{"format": "webspace-logic/1", `+body+`}`), nil, nil)
		if !strings.Contains(strings.Join(problems, "\n"), want) {
			t.Errorf("%s\n  problems %q\n  want %q", body, problems, want)
		}
	}
	if _, problems := LoadBytes([]byte(`{"format": "webspace-logic/9"}`), nil, nil); len(problems) == 0 {
		t.Error("wrong format accepted")
	}
}

func TestEmitDepthPauses(t *testing.T) {
	e := newTest(t, `"vars": {"n": 0}, "rules": [
		{"when": "room.start", "do": [{"emit": "again"}]},
		{"when": "emit", "name": "again", "do": [{"add": "n"}, {"emit": "again"}]}]`)
	if !strings.Contains(e.Paused(), "more than 8 deep") {
		t.Fatalf("paused = %q", e.Paused())
	}
	if got := varOf(t, e, "n"); got != "8" {
		t.Errorf("n = %s, want 8 (depths 1..8 ran)", got)
	}
	// Paused logic ignores input but keeps its state.
	e.Join(1, "k", "a")
	if err := e.Interact(1, "button", -1); err == nil || (!errors.Is(err, ErrPaused) && !errors.Is(err, ErrTooFar)) {
		t.Errorf("interact while paused = %v", err)
	}
}

func TestActionBudgetPauses(t *testing.T) {
	e := newTest(t, `"machines": {"m": {"initial": "a", "states": {
		"a": {"on_enter": [{"goto": "b"}]}, "b": {"on_enter": [{"goto": "a"}]}}}}`)
	if !strings.Contains(e.Paused(), "more than 1000 actions in one tick") {
		t.Fatalf("paused = %q", e.Paused())
	}
}

func TestBudgetResetsEachTick(t *testing.T) {
	// 40 actions per press: 30 presses in one tick go over 1000; one a tick never does.
	acts := strings.Repeat(`{"add": "n"},`, 20)
	body := `"vars": {"n": 0}, "rules": [{"when": "interact", "do": [` + acts[:len(acts)-1] + `]},
		{"when": "interact", "do": [` + acts[:len(acts)-1] + `]}]`
	e := newTest(t, body)
	e.Join(1, "k", "a")
	e.Move(1, [3]float64{0, 0, 0})
	for i := 0; i < 30; i++ {
		e.Tick(time.Duration(i) * 50 * time.Millisecond)
		if err := e.Interact(1, "button", -1); err != nil {
			t.Fatal(err)
		}
	}
	if e.Paused() != "" {
		t.Fatalf("paused with one press a tick: %s", e.Paused())
	}
	for i := 0; i < 30 && e.Paused() == ""; i++ {
		_ = e.Interact(1, "button", -1)
	}
	if e.Paused() == "" {
		t.Fatal("30 presses in one tick did not pause")
	}
}

func TestVariableLimits(t *testing.T) {
	// Text over 1 KB is an error that stops the rule; logic keeps running.
	e := newTest(t, `"vars": {"s": "abcdefghabcdefgh", "after": 0}, "rules": [
		{"when": "room.start", "do": [{"set": "s", "to": "s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s+s"}, {"set": "after", "to": 1}]}]`)
	if errs := e.TakeErrors(); len(errs) != 1 || !strings.Contains(errs[0], "longer than 1024") {
		t.Errorf("errors = %q", errs)
	}
	if varOf(t, e, "after") != "0" || e.Paused() != "" {
		t.Errorf("rule went on after a failed action, or logic paused: %q", e.Paused())
	}

	// A variable keeps its kind.
	e = newTest(t, `"vars": {"n": 0}, "rules": [{"when": "room.start", "do": [{"set": "n", "to": "'x'"}]}]`)
	if errs := e.TakeErrors(); len(errs) != 1 || !strings.Contains(errs[0], "cannot become a text") {
		t.Errorf("errors = %q", errs)
	}

	// Lists stop at 256 items.
	e = newTest(t, `"vars": {"l": []}, "timers": ["t"], "rules": [
		{"when": "room.start", "do": [{"start_timer": "t", "seconds": 0.1}]},
		{"when": "timer.done", "do": [{"push": "l", "value": 1}, {"push": "l", "value": 1}, {"start_timer": "t", "seconds": 0.1}]}]`)
	for i := 1; i <= 200; i++ {
		e.Tick(time.Duration(i) * 100 * time.Millisecond)
	}
	if errs := e.TakeErrors(); len(errs) == 0 || !strings.Contains(errs[0], "more than 256 items") {
		t.Errorf("errors = %q", errs)
	}

	// 64 KB of variables pauses the room's logic.
	e = newTest(t, `"vars": {"a": [], "b": [], "c": []}, "rules": [{"when": "emit", "name": "fill", "do": [
		{"set": "a", "to": "[t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t,t]"},
		{"set": "b", "to": "a"}, {"set": "c", "to": "a"}]}, {"when": "room.start", "do": [{"emit": "fill"}]}],
		"private": {"t": "`+strings.Repeat("x", 1000)+`"}`)
	if !strings.Contains(e.Paused(), "more than 65536 bytes") {
		t.Errorf("paused = %q", e.Paused())
	}
}

func TestPrivateVarsNeverLeave(t *testing.T) {
	e := newTest(t, `"vars": {"shown": 1}, "private": {"secret": "answer-c"},
		"player_vars": {"score": 0}, "private_player_vars": {"pick": "x"},
		"rules": [{"when": "player.join", "do": [{"set": "secret", "to": "'answer-d'"}, {"set_player": "pick", "to": "'y'"},
		{"add_player": "score"}]}]`)
	e.Join(1, "k1", "ann")
	if full, _ := json.Marshal(e.Full(1)); !strings.Contains(string(full), `"shown":1`) {
		t.Errorf("Full lacks public vars: %s", full)
	}
	for _, c := range []*Changes{e.TakeChanges(), e.Full(1)} {
		b, _ := json.Marshal(c)
		s := string(b)
		if strings.Contains(s, "answer") || strings.Contains(s, "pick") || strings.Contains(s, "secret") {
			t.Errorf("private value sent: %s", s)
		}
		if !strings.Contains(s, `"score":1`) {
			t.Errorf("public values missing: %s", s)
		}
	}
}

func TestInteractChecks(t *testing.T) {
	e := newTest(t, `"vars": {"n": 0}, "rules": [{"when": "interact", "target": "button", "do": [{"add": "n"}]}]`)
	if err := e.Interact(9, "button", -1); !errors.Is(err, ErrUnknownPlayer) {
		t.Errorf("unknown player: %v", err)
	}
	e.Join(1, "k", "a")
	if err := e.Interact(1, "button", -1); !errors.Is(err, ErrTooFar) {
		t.Errorf("no position yet: %v", err)
	}
	e.Move(1, [3]float64{0, 0, 3.2}) // range 2.5 + 0.75 slack
	if err := e.Interact(1, "button", -1); err != nil {
		t.Errorf("within slack: %v", err)
	}
	e.Move(1, [3]float64{0, 0, 3.3})
	if err := e.Interact(1, "button", -1); !errors.Is(err, ErrTooFar) {
		t.Errorf("too far: %v", err)
	}
	if err := e.Interact(1, "nope", -1); !errors.Is(err, ErrUnknownTarget) {
		t.Errorf("unknown target: %v", err)
	}
	if err := e.PaneButton(1, "board", "ok", ""); !errors.Is(err, ErrUnknownTarget) {
		t.Errorf("hidden pane: %v", err)
	}
	if err := e.PaneButton(1, "board", "bad name", ""); !errors.Is(err, ErrBadInput) {
		t.Errorf("bad button: %v", err)
	}
	if varOf(t, e, "n") != "1" {
		t.Errorf("n = %s", varOf(t, e, "n"))
	}
}

func TestZonesAndLeaveOrder(t *testing.T) {
	e := newTest(t, `"vars": {"log": []}, "rules": [
		{"when": "zone.enter", "do": [{"push": "log", "value": "'+' + event.zone"}]},
		{"when": "zone.exit", "do": [{"push": "log", "value": "'-' + event.zone"}]},
		{"when": "player.leave", "do": [{"push": "log", "value": "'leave ' + player.name"}]}]`)
	e.Join(1, "k", "ann")
	e.Move(1, [3]float64{1, 1, 1})
	e.Tick(50 * time.Millisecond)
	e.Move(1, [3]float64{5, 1, 1})
	e.Tick(100 * time.Millisecond)
	e.Move(1, [3]float64{1, 1, 1})
	e.Tick(150 * time.Millisecond)
	e.Leave(1)
	want := `["+hall","+pad","-pad","+pad","-hall","-pad","leave ann"]`
	if got := varOf(t, e, "log"); got != want {
		t.Errorf("log = %s\nwant %s", got, want)
	}
}

func TestRejoinKeepsPlayerVars(t *testing.T) {
	e := newTest(t, `"player_vars": {"score": 0}, "keep_players_seconds": 10,
		"rules": [{"when": "player.join", "do": [{"add_player": "score", "by": 5}]}]`)
	e.Join(1, "key-a", "a")
	e.Leave(1)
	e.Tick(5 * time.Second)
	e.Join(2, "key-a", "a")
	if c := e.Full(0); !expr.Equal(c.Players[2]["score"], expr.NumValue(10)) {
		t.Errorf("score after quick rejoin = %v", c.Players[2]["score"])
	}
	e.Leave(2)
	e.Tick(16 * time.Second)
	e.Join(3, "key-a", "a")
	if c := e.Full(0); !expr.Equal(c.Players[3]["score"], expr.NumValue(5)) {
		t.Errorf("score after a late rejoin = %v", c.Players[3]["score"])
	}
}

func TestToastRateLimit(t *testing.T) {
	e := newTest(t, `"rules": [{"when": "emit", "name": "hi", "do": [{"toast": "hi"}]},
		{"when": "room.start", "do": [{"emit": "hi"}, {"emit": "hi"}, {"emit": "hi"}, {"emit": "hi"}, {"emit": "hi"},
		{"emit": "hi"}, {"emit": "hi"}, {"emit": "hi"}, {"emit": "hi"}, {"emit": "hi"}]}]`)
	if n := len(e.TakeEffects()); n != 8 {
		t.Errorf("%d toasts, want the burst of 8", n)
	}
	if errs := e.TakeErrors(); len(errs) != 2 {
		t.Errorf("errors = %q", errs)
	}
}

// A toast to one player uses that player's budget, not the room's: twenty
// players pressing at once all hear back, and one player pressing fast loses
// only their own extra toasts.
func TestOwnToastsUsePlayerBudget(t *testing.T) {
	e := newTest(t, `"rules": [{"when": "interact", "do": [{"toast": "pressed", "to": "player.id"}]}]`)
	for id := uint32(1); id <= 20; id++ {
		e.Join(id, fmt.Sprintf("k%d", id), "p")
		e.Move(id, [3]float64{0, 0, 0})
		if err := e.Interact(id, "button", -1); err != nil {
			t.Fatal(err)
		}
	}
	if n := len(e.TakeEffects()); n != 20 {
		t.Errorf("%d toasts for 20 players, want 20", n)
	}
	for range 5 {
		_ = e.Interact(1, "button", -1)
	}
	if n := len(e.TakeEffects()); n != 3 {
		t.Errorf("%d more toasts to one player, want the 3 left of their burst", n)
	}
	if errs := e.TakeErrors(); len(errs) != 2 || !strings.Contains(errs[0], "to one player") {
		t.Errorf("errors = %q", errs)
	}
	e.Tick(2 * time.Second) // their budget refills
	_ = e.Interact(1, "button", -1)
	if n := len(e.TakeEffects()); n != 1 {
		t.Errorf("%d toasts after a pause, want 1", n)
	}
}

func TestChangesAreDeltas(t *testing.T) {
	e := newTest(t, `"vars": {"a": 0, "b": 0}, "timers": ["t"], "rules": [
		{"when": "interact", "do": [{"add": "a"}, {"hide": "door"}, {"light": "lamp", "energy": 3},
		{"show_pane": "board", "data": {"n": "a"}}, {"start_timer": "t", "seconds": 2}]}]`)
	e.TakeChanges()
	e.Join(1, "k", "a")
	e.Move(1, [3]float64{0, 0, 0})
	e.TakeChanges()
	if err := e.Interact(1, "button", -1); err != nil {
		t.Fatal(err)
	}
	c := e.TakeChanges()
	b, _ := json.Marshal(c)
	want := `{"vars":{"a":1},"timers":{"t":{"running":true,"end_ms":2000}},"things":{"door":{"visible":false}},` +
		`"lights":{"lamp":{"on":true,"energy":3}},"panes":{"board":{"visible":true,"data":{"n":1}}}}`
	if string(b) != want {
		t.Errorf("changes\n %s\nwant\n %s", b, want)
	}
	if c := e.TakeChanges(); c != nil {
		t.Errorf("second TakeChanges = %+v", c)
	}
}

func TestFunctions(t *testing.T) {
	p, problems := LoadBytes([]byte(testPublic), []byte(rulesJSON(`"vars": {"r": 0, "p": [], "top": []}, "player_vars": {"score": 0},
		"data": {"qs": "qs.json"}, "rules": [
		{"when": "emit", "name": "go", "do": [{"set": "r", "to": "random(1, 6)"}, {"set": "p", "to": "pick(data.qs, 3)"},
		{"each_player": [{"set_player": "score", "to": "player.id * 10"}]}, {"set": "top", "to": "ranking('score', 2)"}]},
		{"when": "player.join", "if": "room.players == 3", "do": [{"emit": "go"}]}]`)),
		map[string][]byte{"logic/qs.json": []byte(`["a","b","c","d","e"]`)})
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	e := NewEngine(p, Options{Seed: 3})
	e.Start(0)
	e.Join(1, "k1", "one")
	e.Join(2, "k2", "two")
	e.Join(3, "k3", "three")
	if errs := e.TakeErrors(); len(errs) > 0 {
		t.Fatal(errs)
	}
	r := varOf(t, e, "r")
	if r < "1" || r > "6" || len(r) != 1 {
		t.Errorf("random(1, 6) = %s", r)
	}
	var picked []string
	_ = json.Unmarshal([]byte(varOf(t, e, "p")), &picked)
	seen := map[string]bool{}
	for _, x := range picked {
		seen[x] = true
	}
	if len(picked) != 3 || len(seen) != 3 {
		t.Errorf("pick = %v", picked)
	}
	want := `[{"id":3,"name":"three","place":1,"value":30},{"id":2,"name":"two","place":2,"value":20}]`
	if got := varOf(t, e, "top"); got != want {
		t.Errorf("ranking = %s", got)
	}
	// Same seed, same picks.
	e2 := NewEngine(p, Options{Seed: 3})
	e2.Start(0)
	e2.Join(1, "k1", "one")
	e2.Join(2, "k2", "two")
	e2.Join(3, "k3", "three")
	if varOf(t, e2, "p") != varOf(t, e, "p") || varOf(t, e2, "r") != r {
		t.Error("same seed gave different random results")
	}
}

// BenchmarkDemoRound measures a 16-player round of the demo: everyone
// answers, the round reveals and scores.
func BenchmarkDemoRound(b *testing.B) {
	p, problems := Load(os.DirFS(filepath.Join("testdata", "demo")), "logic.json")
	if len(problems) > 0 {
		b.Fatal(problems)
	}
	e := NewEngine(p, Options{Seed: 1})
	e.Start(0)
	for i := uint32(1); i <= 16; i++ {
		e.Join(i, fmt.Sprint("k", i), fmt.Sprint("p", i))
	}
	now := time.Duration(0)
	b.ResetTimer()
	for n := 0; n < b.N; n++ {
		now += 50 * time.Millisecond
		e.Move(1, [3]float64{0, 0, 0})
		e.Tick(now)
		for i := uint32(1); i <= 16; i++ {
			_ = e.PaneButton(i, "answers", "choice", "b")
		}
		e.Move(1, [3]float64{5, 0, 0})
		now += 50 * time.Millisecond
		e.Tick(now)
		e.TakeChanges()
		e.TakeEffects()
	}
}
