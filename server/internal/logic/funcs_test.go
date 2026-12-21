package logic

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

func evalIn(t *testing.T, e *Engine, src string) string {
	t.Helper()
	x, err := expr.Compile(src, allFuncs)
	if err != nil {
		t.Fatalf("%s: %v", src, err)
	}
	v, err := x.Eval(&scope{e: e, ev: &event{}})
	if err != nil {
		return "error: " + err.Error()
	}
	b, _ := v.MarshalJSON()
	return string(b)
}

func TestMapActions(t *testing.T) {
	e := newTest(t, `"vars": {"m": {}, "l": [1, 2, 3], "n": 0},
	  "rules": [{"when": "emit", "name": "go", "do": [
	    {"put": "m", "key": "'a'", "value": {"x": 1, "tags": []}},
	    {"put": "m", "key": 7, "value": 2},
	    {"add": "m", "key": "'count'"},
	    {"add": "m", "key": "'count'", "by": 4},
	    {"set_at": "m", "at": ["'a'", "'x'"], "to": 5},
	    {"set_at": "m", "at": ["'a'", "'new'"], "to": true},
	    {"remove": "m", "key": 7},
	    {"remove": "m", "key": "'missing'"},
	    {"set_at": "l", "at": [1], "to": 20},
	    {"remove": "l", "key": 0}
	  ]},
	  {"when": "emit", "name": "bad1", "do": [{"set_at": "m", "at": ["'zz'", "'x'"], "to": 1}]},
	  {"when": "emit", "name": "bad2", "do": [{"put": "l", "key": "'a'", "value": 1}]},
	  {"when": "emit", "name": "bad3", "do": [{"set_at": "l", "at": [9], "to": 1}]},
	  {"when": "emit", "name": "bad4", "do": [{"put": "m", "key": "'a'", "value": "[[[[1]]]]"}]}]`)
	e.fire(event{kind: "emit", name: "go"})
	if got := varOf(t, e, "m"); got != `{"a":{"new":true,"tags":[],"x":5},"count":5}` {
		t.Fatalf("m = %s", got)
	}
	if got := varOf(t, e, "l"); got != `[20,3]` {
		t.Fatalf("l = %s", got)
	}
	for _, ev := range []string{"bad1", "bad2", "bad3", "bad4"} {
		e.fire(event{kind: "emit", name: ev})
		if errs := e.TakeErrors(); len(errs) != 1 {
			t.Errorf("%s: errors %v", ev, errs)
		}
	}
	for src, want := range map[string]string{
		"keys(m)":             `["a","count"]`,
		"values(m)[1]":        `5`,
		"has(m, 'a')":         `true`,
		"has(m, 'b')":         `false`,
		"has(l, 1)":           `true`,
		"has(l, 2)":           `false`,
		"get(m, 'b', 9)":      `9`,
		"get(m, 'b')":         `null`,
		"get(m.a, 'x')":       `5`,
		"sum(l)":              `23`,
		"count(l)":            `2`,
		"count([1, 2, 1], 1)": `2`,
		"count(m)":            `2`,
		"time_text(45)":       `"45 s"`,
		"time_text(200)":      `"3 min 20 s"`,
		"time_text(7200)":     `"2 h"`,
		"time_text(90000)":    `"1 d 1 h"`,
		"time_text(-5)":       `"0 s"`,
		"keys(l)":             `error: at 1: keys() needs a map, not a list`,
		"sum(m)":              `error: at 1: sum() of a map`,
	} {
		if got := evalIn(t, e, src); got != want {
			t.Errorf("%s = %s, want %s", src, got, want)
		}
	}
}

func TestTodayUsesTimeZone(t *testing.T) {
	// 2026-01-01 17:30 UTC is 2026-01-02 01:30 in Singapore.
	wall := time.Date(2026, 1, 1, 17, 30, 0, 0, time.UTC)
	p := load(t, rulesJSON(`"vars": {"x": 0}, "time_zone": "Asia/Singapore"`))
	e := NewEngine(p, Options{Seed: 1, Wall: func() time.Time { return wall }})
	e.Start(0)
	want := wall.Add(8*time.Hour).Unix() / 86400
	if got := evalIn(t, e, "today()"); got != expr.FormatNum(float64(want)) {
		t.Fatalf("today() = %s, want %d", got, want)
	}
	if got := evalIn(t, e, "now()"); got != expr.FormatNum(float64(wall.Unix())) {
		t.Fatalf("now() = %s", got)
	}
	// date_text() reads the day in the rules' zone: 17:30 UTC on 1 Jan is
	// already 2 Jan in Singapore.
	if got := evalIn(t, e, "date_text(now())"); got != `"2 Jan"` {
		t.Fatalf("date_text(now()) = %s", got)
	}
	if got := evalIn(t, e, "date_text(now() - 86400 * 40)"); got != `"23 Nov"` {
		t.Fatalf("date_text 40 days back = %s", got)
	}
	if got := evalIn(t, e, "date_text('x')"); !strings.HasPrefix(got, "error:") {
		t.Fatalf("date_text('x') = %s", got)
	}
	for y := -400; y <= 2400; y += 97 {
		d := time.Date(y, 3, 1, 0, 0, 0, 0, time.UTC)
		if got := dayNumber(y, 3, 1); got != d.Unix()/86400 && d.Unix() >= 0 {
			t.Fatalf("dayNumber(%d) = %d, want %d", y, got, d.Unix()/86400)
		}
	}
	if _, problems := LoadBytes([]byte(testPublic), []byte(rulesJSON(`"time_zone": "Mars/Base"`)), nil); len(problems) == 0 {
		t.Fatal("unknown time zone accepted")
	}
}

func TestKeyedTimers(t *testing.T) {
	e := newTest(t, `"vars": {"done": []}, "timers": ["grow"],
	  "rules": [
	    {"when": "emit", "name": "plant", "do": [{"start_timer": "grow", "key": "event.value", "seconds": 2}]},
	    {"when": "emit", "name": "stop", "do": [{"stop_timer": "grow", "key": "event.value"}]},
	    {"when": "timer.done", "timer": "grow", "do": [{"push": "done", "value": "event.key"}]}]`)
	e.fire(event{kind: "emit", name: "plant", value: expr.TextValue("b")})
	e.Tick(time.Second)
	e.fire(event{kind: "emit", name: "plant", value: expr.TextValue("a")})
	e.fire(event{kind: "emit", name: "plant", value: expr.NumValue(3)})
	e.fire(event{kind: "emit", name: "stop", value: expr.NumValue(3)})
	if got := evalIn(t, e, "timer.left('grow', 'a')"); got != "2" {
		t.Fatalf("left a = %s", got)
	}
	if got := evalIn(t, e, "timer.running('grow')"); got != "false" {
		t.Fatalf("unkeyed running = %s", got)
	}
	e.Tick(3 * time.Second)
	if got := varOf(t, e, "done"); got != `["b","a"]` {
		t.Fatalf("done = %s", got)
	}
	if e.nKeyed != 0 {
		t.Fatalf("keyed timers left: %d", e.nKeyed)
	}
	for i := 0; i <= MaxKeyedTimers; i++ {
		e.fire(event{kind: "emit", name: "plant", value: expr.NumValue(float64(i))})
		if i%500 == 0 {
			e.Tick(3 * time.Second) // a new tick's action budget
		}
	}
	if errs := e.TakeErrors(); len(errs) != 1 || !strings.Contains(errs[0], "keyed timers") {
		t.Fatalf("limit errors %v", errs)
	}
}

func TestJoinFirstAndPlayerKey(t *testing.T) {
	e := newTest(t, `"vars": {"log": []}, "keep_players_seconds": 60,
	  "rules": [{"when": "player.join", "do": [{"push": "log", "value": "[player.key, event.first, event.away]"}]}]`)
	e.Join(1, "abc", "A")
	e.Tick(10 * time.Second)
	e.Leave(1)
	e.Tick(25 * time.Second)
	e.Join(2, "abc", "A")
	id := KeyID("abc")
	if len(id) != 12 || strings.ToLower(id) != id {
		t.Fatalf("KeyID %q", id)
	}
	if got := varOf(t, e, "log"); got != `[["`+id+`",true,0],["`+id+`",false,15]]` {
		t.Fatalf("log = %s", got)
	}
}

func TestDebugListsSaved(t *testing.T) {
	e := newTest(t, `"vars": {"coins": 0, "round": 0}, "player_vars": {"bag": []}, "timers": ["grow", "tick"],
	  "saved": ["coins", "bag", "grow"]`)
	b, _ := json.Marshal(e.Debug()["saved"])
	if string(b) != `{"player_vars":["bag"],"timers":["grow"],"vars":["coins"]}` {
		t.Fatalf("saved = %s", b)
	}
	if _, ok := newTest(t, `"vars": {"n": 0}`).Debug()["saved"]; ok {
		t.Fatal("saved listed without saved variables")
	}
}
