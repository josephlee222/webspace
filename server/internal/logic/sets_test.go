package logic

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"
)

const setsPublic = `{"format": "webspace-logic/1",
  "sets": {"plots": {"grid": {"at": [0, 0, 0], "columns": 3, "rows": 2, "step": [2, 3]},
    "models": {"sign": "models/sign.glb", "soil": "models/soil.glb", "carrot": "models/carrot.glb"},
    "initial": "sign", "labels": ["For sale"], "prompts": {"sign": "Buy", "carrot": "Harvest"}, "range": 1.5}},
  "hud": [{"icon": "coins", "label": "Coins", "value": "me.coins"}],
  "min_app": "0.3.0"}`

func TestSetsLayOutAndChange(t *testing.T) {
	p, problems := LoadBytes([]byte(setsPublic), []byte(rulesJSON(`"vars": {"sold": 0, "last": -1},
		"rules": [{"when": "interact", "target": "plots", "do": [
			{"set": "last", "to": "event.index"},
			{"if": "set_model('plots', event.index) == 'sign'",
			 "then": [{"set_item": "plots", "index": "event.index", "model": "'soil'", "label": "{{player.name}}'s plot"},
			          {"add": "sold"}],
			 "else": [{"set_item": "plots", "index": "event.index", "model": "''", "label": ""}]}]}]`)), nil)
	if len(problems) > 0 {
		t.Fatal(strings.Join(problems, "\n"))
	}
	set := p.Public.Sets["plots"]
	pts := set.Points()
	if len(pts) != 6 || pts[4] != [3]float64{2, 0, 3} {
		t.Fatalf("grid points %v", pts)
	}
	e := NewEngine(p, Options{Seed: 1})
	e.Start(0)
	full, _ := json.Marshal(e.Full(0).Sets["plots"])
	if !strings.HasPrefix(string(full), `{"0":{"model":"sign","label":"For sale"},"1":{"model":"sign"}`) {
		t.Errorf("starting items %s", full)
	}
	e.TakeChanges()
	e.Join(1, "k", "ada")
	e.Move(1, [3]float64{2, 0, 3.5})
	e.TakeChanges()
	if err := e.Interact(1, "plots", 0); !errors.Is(err, ErrTooFar) {
		t.Errorf("item 0 is 3.6 m away: %v", err)
	}
	if err := e.Interact(1, "plots", 9); !errors.Is(err, ErrUnknownTarget) {
		t.Errorf("no item 9: %v", err)
	}
	if err := e.Interact(1, "plots", -1); !errors.Is(err, ErrUnknownTarget) {
		t.Errorf("a set needs an index: %v", err)
	}
	if err := e.Interact(1, "plots", 4); err != nil {
		t.Fatal(err)
	}
	got, _ := json.Marshal(e.TakeChanges().Sets)
	if string(got) != `{"plots":{"4":{"model":"soil","label":"ada's plot"}}}` {
		t.Errorf("changes %s", got)
	}
	if v := mustGet(t, e, "last"); v != "4" {
		t.Errorf("event.index gave %s", v)
	}
	// Soil has no prompt: nothing to press until it grows.
	if err := e.Interact(1, "plots", 4); !errors.Is(err, ErrUnknownTarget) {
		t.Errorf("soil has no prompt: %v", err)
	}
	if e.MinApp() != "0.3.0" {
		t.Errorf("min_app %q", e.MinApp())
	}
}

func mustGet(t *testing.T, e *Engine, name string) string {
	t.Helper()
	v, err := (&scope{e: e, ev: &event{}}).Lookup([]string{name})
	if err != nil {
		t.Fatal(err)
	}
	return v.String()
}

func TestSetProblems(t *testing.T) {
	cases := map[string]string{
		`"sets": {"a": {"models": {"m": "m.glb"}}}`:                                                                                       "sets.a: needs positions or a grid",
		`"sets": {"a": {"positions": [[0,0,0]], "models": {"m": "m.png"}}}`:                                                               `must be a .glb file`,
		`"sets": {"a": {"positions": [[0,0,0]], "models": {"m": "m.glb"}, "initial": "x"}}`:                                               `initial "x" is not one of its models`,
		`"sets": {"a": {"positions": [[0,0,0]], "models": {"m": "m.glb"}, "prompts": {"x": "Go"}}}`:                                       "prompts.x is not one of its models",
		`"sets": {"a": {"grid": {"at": [0,0,0], "columns": 20, "rows": 20, "step": [1,1]}, "models": {"m": "m.glb"}}}`:                    "256 items at most",
		`"sets": {"a": {"positions": [[0,0,0]], "models": {"m": "m.glb"}, "labels": ["x", "y"]}}`:                                         "more labels than it has items",
		`"interactables": {"a": {"at": [0,0,0]}}, "sets": {"a": {"positions": [[0,0,0]], "models": {"m": "m.glb"}}}`:                      "an interactable has the same name",
		`"hud": [{"icon": "coins", "label": "Coins", "value": "data.coins"}]`:                                                             "hud[0].value must be a binding",
		`"hud": [{"icon": "Coins!", "label": "", "value": "me.coins"}]`:                                                                   "hud[0].icon must be an icon name",
		`"hud": [{"icon": "clock", "label": "Left", "value": "vars.a", "timer": "round"}]`:                                                "hud[0] has both value and timer",
		`"hud": [{"icon": "clock", "label": "Left", "value": "vars.a", "if": "data.x"}]`:                                                  "hud[0].if must be a binding",
		`"hud": [{"icon": "clock", "label": "Left", "timer": "round"}]`:                                                                   `hud[0].timer "round" is not a timer in rules.json`,
		`"hud": [` + strings.Repeat(`{"icon": "a", "label": "A", "value": "me.a"},`, 6) + `{"icon": "a", "label": "A", "value": "me.a"}]`: "more than 6 stats",
		`"min_app": "soon"`: `min_app "soon" must be a version`,
	}
	for public, want := range cases {
		_, problems := LoadBytes([]byte(`{"format": "webspace-logic/1", `+public+`}`), nil, nil)
		if !strings.Contains(strings.Join(problems, "\n"), want) {
			t.Errorf("%s: want %q, got %v", public, want, problems)
		}
	}
	rules := map[string]string{
		`"rules": [{"when": "room.start", "do": [{"set_item": "nope", "index": 0}]}]`:      `set_item "nope" is not a set in logic.json`,
		`"rules": [{"when": "room.start", "do": [{"set_item": "plots", "model": "'x'"}]}]`: `set_item needs "index"`,
	}
	for r, want := range rules {
		_, problems := LoadBytes([]byte(setsPublic), []byte(rulesJSON(r)), nil)
		if !strings.Contains(strings.Join(problems, "\n"), want) {
			t.Errorf("%s: want %q, got %v", r, want, problems)
		}
	}
}

// Six chips may be declared (0.4.0), with conditions and timer chips.
func TestHudConditionsAndTimers(t *testing.T) {
	public := `{"format": "webspace-logic/1", "hud": [
		{"icon": "coins", "label": "Coins", "value": "me.coins"},
		{"icon": "target", "label": "match", "value": "me.match", "if": "me.building"},
		{"icon": "clock", "label": "left", "timer": "round", "if": "!vars.idle"},
		{"icon": "star", "label": "stars", "value": "me.stars"},
		{"icon": "trophy", "label": "wins", "value": "me.wins"},
		{"icon": "users", "label": "here", "value": "vars.here"}]}`
	p, problems := LoadBytes([]byte(public), []byte(rulesJSON(`"timers": ["round"], "rules": []`)), nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	if h := p.Public.Hud[2]; h.Timer != "round" || h.If != "!vars.idle" || h.Value != "" {
		t.Errorf("timer chip %+v", h)
	}
}

func TestSetItemRefusesUnknownModels(t *testing.T) {
	p, problems := LoadBytes([]byte(setsPublic), []byte(rulesJSON(`"rules": [{"when": "emit", "name": "x", "do": [
		{"set_item": "plots", "index": "event.value", "model": "'tree'"}]}]`)), nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	var logged []string
	e := NewEngine(p, Options{Seed: 1, Log: func(m string) { logged = append(logged, m) }})
	e.Start(0)
	e.TakeChanges()
	e.fire(event{kind: "emit", name: "x", value: mustValue(2.0)})
	if ch := e.TakeChanges(); ch != nil && len(ch.Sets) > 0 {
		t.Errorf("changed %v", ch.Sets)
	}
	if !strings.Contains(strings.Join(logged, "\n"), `"tree" is not one of its models`) {
		t.Errorf("logged %v", logged)
	}
}
