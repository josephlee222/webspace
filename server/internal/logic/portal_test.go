package logic

import (
	"encoding/json"
	"strings"
	"testing"
)

const portalPublic = `{"format": "webspace-logic/1",
  "interactables": {"lever": {"at": [0,0,0]}},
  "portals": {"farm": {"node": "farm_gate"}, "vault": {"active": false}}}`

func TestPortalStateClosesAndOpens(t *testing.T) {
	p, problems := LoadBytes([]byte(portalPublic), []byte(rulesJSON(`"vars": {"open": false}, "rules": [
		{"when": "interact", "do": [{"set": "open", "to": "not open"}, {"portal_state": "farm", "active": "not open"},
		{"portal_state": "vault", "active": "open"}]}]`)), nil)
	if len(problems) > 0 {
		t.Fatal(strings.Join(problems, "\n"))
	}
	if got := p.Public.Portals["farm"].NodeOf("farm"); got != "farm_gate" {
		t.Errorf("node %q", got)
	}
	if got := p.Public.Portals["vault"].NodeOf("vault"); got != "vault" {
		t.Errorf("default node %q", got)
	}
	if !strings.Contains(p.Summary(), "2 portals") {
		t.Errorf("summary %q", p.Summary())
	}
	e := NewEngine(p, Options{Seed: 7})
	e.Start(0)
	full, _ := json.Marshal(e.Full(0).Portals)
	if string(full) != `{"farm":{"active":true},"vault":{"active":false}}` {
		t.Errorf("starting portals %s", full)
	}
	e.TakeChanges()
	e.Join(1, "k", "a")
	e.Move(1, [3]float64{0, 0, 0})
	e.TakeChanges()
	if err := e.Interact(1, "lever", -1); err != nil {
		t.Fatal(err)
	}
	got, _ := json.Marshal(e.TakeChanges().Portals)
	if string(got) != `{"farm":{"active":false},"vault":{"active":true}}` {
		t.Errorf("changes %s", got)
	}
	if err := e.Interact(1, "lever", -1); err != nil {
		t.Fatal(err)
	}
	got, _ = json.Marshal(e.TakeChanges().Portals)
	if string(got) != `{"farm":{"active":true},"vault":{"active":false}}` {
		t.Errorf("changes back %s", got)
	}
}

func TestPortalStateProblems(t *testing.T) {
	cases := map[string]string{
		`"rules": [{"when": "room.start", "do": [{"portal_state": "gone", "active": false}]}]`: `portal_state "gone" is not a portal in logic.json`,
		`"rules": [{"when": "room.start", "do": [{"portal_state": "farm"}]}]`:                  `portal_state needs "active"`,
	}
	for rules, want := range cases {
		_, problems := LoadBytes([]byte(portalPublic), []byte(rulesJSON(rules)), nil)
		if !strings.Contains(strings.Join(problems, "\n"), want) {
			t.Errorf("%s: problems %q, want %q", rules, problems, want)
		}
	}
	_, problems := LoadBytes([]byte(`{"format": "webspace-logic/1", "portals": {"bad name": {}}}`), nil, nil)
	if len(problems) == 0 {
		t.Error("a bad portal name passed")
	}
	p, _ := LoadBytes([]byte(portalPublic), []byte(rulesJSON(`"rules": [{"when": "room.start",
		"do": [{"portal_state": "farm", "active": "'yes'"}]}]`)), nil)
	e := NewEngine(p, Options{Seed: 7})
	e.Start(0)
	if errs := e.TakeErrors(); len(errs) != 1 || !strings.Contains(errs[0], "need true or false") {
		t.Errorf("errors %q", errs)
	}
}
