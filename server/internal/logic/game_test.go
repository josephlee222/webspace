package logic

import (
	"fmt"
	"strings"
	"testing"
	"time"
)

const gamePublic = `{"format": "webspace-logic/1",
  "zones": {"ring": {"box": [[-3,-1,-3],[3,3,3]], "round": true}, "square": {"box": [[-3,-1,-3],[3,3,3]]}},
  "sets": {"coins": {"positions": [[10,0,0],[12,0,0]], "models": {"coin": "models/coin.glb"}, "initial": "coin", "touch": 1}},
  "interactables": {"spot": {"at": [0,0,0]}}}`

func gameEngine(t *testing.T, body string) *Engine {
	t.Helper()
	p, problems := LoadBytes([]byte(gamePublic), []byte(rulesJSON(body)), nil)
	if len(problems) > 0 {
		t.Fatal(strings.Join(problems, "\n"))
	}
	e := NewEngine(p, Options{Seed: 3})
	e.Start(0)
	return e
}

// walk moves player id and lets one tick notice.
func walk(e *Engine, id uint32, x, y, z float64) {
	e.Move(id, [3]float64{x, y, z})
	e.Tick(e.Now() + 50*time.Millisecond)
}

func noErrors(t *testing.T, e *Engine) {
	t.Helper()
	if errs := e.TakeErrors(); len(errs) > 0 || e.Paused() != "" {
		t.Fatalf("errors %v, paused %q", errs, e.Paused())
	}
}

func TestRoundZonesHaveNoCorners(t *testing.T) {
	e := gameEngine(t, `"vars": {"round": 0, "square": 0}, "rules": [
		{"when": "zone.enter", "zone": "ring", "do": [{"add": "round"}]},
		{"when": "zone.enter", "zone": "square", "do": [{"add": "square"}]}]`)
	e.Join(1, "k", "ada")
	walk(e, 1, 2.8, 0, 2.8)
	if r, s := mustGet(t, e, "round"), mustGet(t, e, "square"); r != "0" || s != "1" {
		t.Errorf("in the corner: round %s, square %s", r, s)
	}
	walk(e, 1, 2.8, 0, 0)
	if r := mustGet(t, e, "round"); r != "1" {
		t.Errorf("at the edge of the circle: %s", r)
	}
}

func TestTouchFiresOnceUntilTheItemComesBack(t *testing.T) {
	e := gameEngine(t, `"vars": {"n": 0, "item": -1}, "rules": [
		{"when": "touch", "target": "coins", "do": [
			{"add": "n"}, {"set": "item", "to": "event.index"}, {"set_item": "coins", "index": "event.index", "model": "''"}]},
		{"when": "interact", "do": [{"reset": ["coins"]}]}]`)
	e.Join(1, "k", "ada")
	e.Join(2, "l", "bo")
	step := func(want string, id uint32, x, y float64) {
		t.Helper()
		walk(e, id, x, y, 0)
		if got := mustGet(t, e, "n"); got != want {
			t.Errorf("at %g,%g: %s touches, want %s", x, y, got, want)
		}
	}
	step("0", 1, 8.5, 0) // 1.5 m away
	step("0", 1, 10, 5)  // on a roof above it
	step("1", 1, 10.5, 0)
	step("1", 1, 10, 0) // still there, and the coin is gone
	step("1", 2, 10, 0) // nothing left for the next one
	step("2", 2, 12, 0)
	if got := mustGet(t, e, "item"); got != "1" {
		t.Errorf("event.index %s", got)
	}
	// Both coins come back under people's feet: each is touched anew.
	e.Join(3, "m", "cy")
	walk(e, 3, 0, 0, 0)
	if err := e.Interact(3, "spot", -1); err != nil {
		t.Fatal(err)
	}
	e.Tick(e.Now() + 50*time.Millisecond)
	if got := mustGet(t, e, "n"); got != "4" {
		t.Errorf("after they came back: %s touches", got)
	}
	noErrors(t, e)
}

func TestResetGoesBackToTheStart(t *testing.T) {
	e := gameEngine(t, `"vars": {"total": 5}, "player_vars": {"score": 2}, "rules": [
		{"when": "player.join", "do": [{"add": "total"}, {"add_player": "score", "by": 3}, {"set_item": "coins", "index": "0", "model": "''"}]},
		{"when": "interact", "if": "player.name == 'ada'", "do": [{"reset": ["score"], "who": "player.id"}]},
		{"when": "interact", "if": "player.name == 'bo'", "do": [{"reset": ["total", "score", "coins"]}]}]`)
	e.Join(1, "k", "ada")
	e.Join(2, "l", "bo")
	walk(e, 1, 0, 0, 0)
	walk(e, 2, 0, 0, 0)
	scores := func() string { return mustGet(t, e, "total") + fmt.Sprint(e.players[0].vars, e.players[1].vars) }
	before := scores()
	if err := e.Interact(1, "spot", -1); err != nil {
		t.Fatal(err)
	}
	if a, b := e.players[0].vars[0].String(), e.players[1].vars[0].String(); a != "2" || b != "5" {
		t.Errorf("one player's reset: ada %s, bo %s (before: %s)", a, b, before)
	}
	if err := e.Interact(2, "spot", -1); err != nil {
		t.Fatal(err)
	}
	if b, n, m := e.players[1].vars[0].String(), mustGet(t, e, "total"), e.sets["coins"][0].Model; b != "2" || n != "5" || m != "coin" {
		t.Errorf("everyone's reset: bo %s, total %s, coin %q", b, n, m)
	}
	noErrors(t, e)
}

func TestSplitPlayersKeepsTeamsEven(t *testing.T) {
	e := gameEngine(t, `"player_vars": {"team": 0}, "rules": [
		{"when": "player.join", "do": [{"split_players": "team", "into": 3, "who": "player.id"}]},
		{"when": "interact", "do": [{"split_players": "team", "into": 3}]}]`)
	teams := func() string {
		out := ""
		for _, pl := range e.players {
			out += pl.vars[0].String()
		}
		return out
	}
	for i := uint32(1); i <= 7; i++ {
		e.Join(i, fmt.Sprint("k", i), fmt.Sprint("p", i))
	}
	if got := teams(); got != "1231231" {
		t.Fatalf("joining fills the smallest team: %s", got)
	}
	// Two of team 2 leave: 1 3 1 3 1 is uneven by two, so one of team 1 moves
	// and everyone else stays.
	e.Leave(2)
	e.Leave(5)
	walk(e, 1, 0, 0, 0)
	if err := e.Interact(1, "spot", -1); err != nil {
		t.Fatal(err)
	}
	if got := teams(); got != "13132" {
		t.Errorf("a new round: %s", got)
	}
	noErrors(t, e)
}

func TestPlayerValues(t *testing.T) {
	e := gameEngine(t, `"vars": {"all": [], "here": []}, "player_vars": {"side": 0}, "rules": [
		{"when": "player.join", "do": [{"set_player": "side", "to": "player.id % 3"}]},
		{"when": "interact", "do": [{"set": "all", "to": "player_values('side')"}, {"set": "here", "to": "player_values('side', 'ring')"}]}]`)
	for i := uint32(1); i <= 5; i++ {
		e.Join(i, fmt.Sprint("k", i), fmt.Sprint("p", i))
	}
	for i := uint32(1); i <= 5; i++ {
		x := 50.0
		if i == 1 || i == 3 || i == 4 {
			x = 0
		}
		walk(e, i, x, 0, 0)
	}
	if err := e.Interact(1, "spot", -1); err != nil {
		t.Fatal(err)
	}
	// Sides 1, 2, 0, 1, 2: each once, and 0 stands for nobody.
	if a, h := varOf(t, e, "all"), varOf(t, e, "here"); a != "[1,2]" || h != "[1]" {
		t.Errorf("all %s, in the ring %s", a, h)
	}
	noErrors(t, e)
}

func TestTeleportToAWorkedOutPlace(t *testing.T) {
	e := gameEngine(t, `"private": {"spots": ["Red", "Blue"]}, "player_vars": {"team": 2}, "rules": [
		{"when": "interact", "do": [{"teleport": "{{spots[player.team - 1]}}"}]}]`)
	e.Join(1, "k", "ada")
	walk(e, 1, 0, 0, 0)
	e.TakeEffects()
	if err := e.Interact(1, "spot", -1); err != nil {
		t.Fatal(err)
	}
	if fx := fmt.Sprintf("%+v", e.TakeEffects()); !strings.Contains(fx, "Blue") {
		t.Errorf("effects %s", fx)
	}
	noErrors(t, e)
}

func TestGameProblems(t *testing.T) {
	const rounds = `"vars": {"game_phase": "", "game_scores": [], "game_winner": 0, "game_says": ""},
		"player_vars": {"team": 0, "game_side": 0, "game_score": 0}, "timers": ["game_clock"]`
	round := `"round": {"win": "most", "seconds": 60, "players": 2}`
	teams := `"team": "team", "teams": [{"name": "Red", "color": "#ff0000"}, {"name": "Blue", "color": "#0000ff"}]`
	for _, c := range []struct{ game, rules, want string }{
		{teams + "," + round, rounds, ""},
		{`"teams": [{"name": "Red", "color": "#ff0000"}], "team": "team"`, rounds, "teams lists 2 to 4 teams"},
		{`"team": "team"`, rounds, "teams needs team"},
		{`"team": "team", "teams": [{"name": "", "color": "red"}, {"name": "B", "color": "#0000ff"}]`, rounds, "must be #rrggbb"},
		{strings.Replace(round, "most", "best", 1), rounds, `win "best" is not one of`},
		{strings.Replace(round, "60", "5", 1), rounds, "seconds must be 15 to 3600"},
		{strings.Replace(round, `"players": 2`, `"players": 0`, 1), rounds, "players is at least 1"},
		{round, strings.Replace(rounds, `"game_says": ""`, `"other": ""`, 1), `needs "game_says" in vars`},
		{round, strings.Replace(rounds, `"game_side": 0, `, "", 1), `needs "game_side" in player_vars`},
		{round, strings.Replace(rounds, `["game_clock"]`, `[]`, 1), `needs the timer "game_clock"`},
		{teams, `"player_vars": {}`, `needs "team" in player_vars`},
	} {
		public := strings.Replace(gamePublic, `"zones"`, `"game": {`+c.game+`}, "zones"`, 1)
		_, problems := LoadBytes([]byte(public), []byte(rulesJSON(c.rules)), nil)
		got := strings.Join(problems, "\n")
		if (c.want == "") != (got == "") || !strings.Contains(got, c.want) {
			t.Errorf("%s\n got  %q\n want %q", c.game, got, c.want)
		}
	}
}
