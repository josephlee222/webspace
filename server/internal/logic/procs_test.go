package logic

import (
	"strings"
	"testing"
)

// A proc runs with its arguments, can call another proc, and sees the
// caller's player (0.4.0 R.11).
func TestProcsRunWithArgs(t *testing.T) {
	e := newTest(t, `"vars": {"total": 0, "last": ""}, "player_vars": {"coins": 0},
	  "procs": {
	    "pay": {"args": ["amount", "why"], "player": true, "do": [
	      {"add_player": "coins", "by": "arg.amount"},
	      {"call": "note", "args": {"text": "arg.why"}},
	      {"add": "total", "by": "arg.amount"}]},
	    "note": {"args": ["text"], "do": [{"set": "last", "to": "arg.text"}]}
	  },
	  "rules": [{"when": "interact", "target": "button", "do": [
	    {"call": "pay", "args": {"amount": 3, "why": "'button'"}},
	    {"call": "pay", "args": {"amount": "player.coins", "why": "'double'"}}]}]`)
	e.Join(1, "k1", "Ann")
	e.Move(1, [3]float64{0, 0, 0})
	if err := e.Interact(1, "button", -1); err != nil {
		t.Fatal(err)
	}
	if got := varOf(t, e, "total"); got != "6" {
		t.Fatalf("total = %s, want 6 (3, then the 3 coins the first call paid)", got)
	}
	if got := varOf(t, e, "last"); got != `"double"` {
		t.Fatalf("last = %s", got)
	}
}

func TestProcProblems(t *testing.T) {
	cases := map[string]string{
		`"procs": {"a": {"do": [{"call": "a"}]}}`:                               `procs call themselves: a -> a`,
		`"procs": {"a": {"do": [{"call": "b"}]}, "b": {"do": [{"call": "a"}]}}`: `procs call themselves`,
		`"procs": {"a": {"do": [{"call": "b"}]}, "b": {"do": [{"call": "c"}]}, "c": {"do": [{"call": "d"}]},
		  "d": {"do": [{"call": "e"}]}, "e": {"do": [{"chat": "hi"}]}}`: `procs.a calls procs 5 deep, more than 4`,
		`"vars": {"x": 0}, "procs": {"a": {"args": ["n"], "do": [{"set": "x", "to": "arg.m"}]}}`:   `"m" is not an argument of a`,
		`"vars": {"x": 0}, "rules": [{"when": "room.start", "do": [{"set": "x", "to": "arg.n"}]}]`: `arg is only inside procs`,
		`"procs": {"a": {"args": ["n"], "do": [{"chat": "hi"}]}},
		  "rules": [{"when": "room.start", "do": [{"call": "a", "args": {"z": 1}}]}]`: `a takes no argument "z"`,
		`"procs": {"a": {"player": true, "do": [{"chat": "hi"}]}},
		  "rules": [{"when": "room.start", "do": [{"call": "a"}]}]`: `uses the current player and there is none here`,
		`"rules": [{"when": "room.start", "do": [{"call": "nope"}]}]`:            `call "nope" is not a proc in procs`,
		`"player_vars": {"c": 0}, "procs": {"a": {"do": [{"add_player": "c"}]}}`: `has no player here`,
	}
	for body, want := range cases {
		_, problems := LoadBytes([]byte(testPublic), []byte(rulesJSON(body)), nil)
		if !strings.Contains(strings.Join(problems, "\n"), want) {
			t.Errorf("%s\nwant %q in:\n%s", body, want, strings.Join(problems, "\n"))
		}
	}
	// Four deep is fine.
	load(t, rulesJSON(`"procs": {"a": {"do": [{"call": "b"}]}, "b": {"do": [{"call": "c"}]},
	  "c": {"do": [{"call": "d"}]}, "d": {"do": [{"chat": "hi"}]}},
	  "rules": [{"when": "room.start", "do": [{"call": "a"}]}]`))
}
