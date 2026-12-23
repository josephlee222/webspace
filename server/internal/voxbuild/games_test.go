package voxbuild

import (
	"bytes"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/pieces"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// gameCase is testdata/games/<name>.json: a game, the pieces it is played
// with, and a wsd logic test script of stand-in players who play it through.
type gameCase struct {
	About  string          `json:"about"`
	Game   json.RawMessage `json:"game"`
	Pieces json.RawMessage `json:"pieces"`
	Script json.RawMessage `json:"script"`
}

// buildGame builds a small space with the game and pieces and loads its logic.
func buildGame(t testing.TB, game, placed string) *logic.Program {
	t.Helper()
	lib, err := pieces.Default()
	if err != nil {
		t.Fatal(err)
	}
	dir := exampleSpace(t, lib, "spawn")
	doc := lib.ExampleDoc("spawn")
	doc.Set("version", pyjson.Int(Version))
	for k, text := range map[string]string{"game": game, "pieces": placed} {
		v, err := pyjson.Parse([]byte(text))
		if err != nil {
			t.Fatal(err)
		}
		doc.Set(k, v)
	}
	if err := os.WriteFile(filepath.Join(dir, Source), pyjson.Indent(doc, 2), 0o644); err != nil {
		t.Fatal(err)
	}
	sp, err := Build(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := sp.Write(dir, false); err != nil {
		t.Fatal(err)
	}
	return valid(t, dir)
}

// TestGamesPlayThrough plays whole rounds of every way to win: the scores,
// the winners and the next round are what the script says.
func TestGamesPlayThrough(t *testing.T) {
	files, _ := filepath.Glob("testdata/games/*.json")
	if len(files) < 5 {
		t.Fatalf("%d games", len(files))
	}
	for _, f := range files {
		t.Run(strings.TrimSuffix(filepath.Base(f), ".json"), func(t *testing.T) {
			data, err := os.ReadFile(f)
			if err != nil {
				t.Fatal(err)
			}
			var c gameCase
			if err := json.Unmarshal(data, &c); err != nil {
				t.Fatal(err)
			}
			p := buildGame(t, string(c.Game), string(c.Pieces))
			var out bytes.Buffer
			if code, err := logic.RunScript(p, c.Script, &out); err != nil || code != 0 {
				t.Fatalf("exit %d, %v\n%s", code, err, out.String())
			}
		})
	}
}

// TestNewPiecesInAnOlderSource: a space made before games takes the pieces
// that don't need one, though its file says version 9.
func TestNewPiecesInAnOlderSource(t *testing.T) {
	lib, err := pieces.Default()
	if err != nil {
		t.Fatal(err)
	}
	dir := exampleSpace(t, lib, "checkpoint")
	doc := lib.ExampleDoc("checkpoint")
	doc.Set("version", pyjson.Int(9))
	if err := os.WriteFile(filepath.Join(dir, Source), pyjson.Indent(doc, 2), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := Build(dir); err != nil {
		t.Error(err)
	}
}

// TestGamesUseEveryLine: the games above play each When and If line, and each
// Then line that is for games, so none is only checked for its spelling.
func TestGamesUseEveryLine(t *testing.T) {
	lib, err := pieces.Default()
	if err != nil {
		t.Fatal(err)
	}
	var all strings.Builder
	files, _ := filepath.Glob("testdata/games/*.json")
	for _, f := range files {
		data, err := os.ReadFile(f)
		if err != nil {
			t.Fatal(err)
		}
		all.Write(data)
	}
	played := all.String()
	for key, defs := range map[string]*pyjson.Object{"on": lib.Whens, "is": lib.Ifs, "do": lib.Steps} {
		for _, name := range defs.Keys() {
			def, _ := defs.Get(name)
			forGames, _ := def.(*pyjson.Object).Get("game")
			if key == "do" && forGames != true {
				continue // the pieces' own logic tests play these
			}
			if !strings.Contains(played, `{"`+key+`": "`+name+`"`) {
				t.Errorf("no game in testdata/games has a line with %q: %q", key, name)
			}
		}
	}
}

// busyGame is a game at its limits: 24 rules, 4 teams, 8 counters.
func busyGame(t testing.TB) *logic.Program {
	t.Helper()
	teams := `[{"name": "A", "colour": "#e5484d"}, {"name": "B", "colour": "#3e7bfa"}, {"name": "C", "colour": "#30a46c"}, {"name": "D", "colour": "#f5a524"}]`
	var counters, rules, placed []string
	for i := range 8 {
		counters = append(counters, fmt.Sprintf(`{"name": "c%d", "title": "C%d", "each": %t, "show": false}`, i, i, i%2 == 0))
		placed = append(placed, fmt.Sprintf(`{"kind": "zone", "name": "z%d", "position": [%d, 0, 0], "settings": {"width": 6}}`, i, i*3-12))
	}
	for i := range 24 {
		z := i % 8
		switch i % 3 {
		case 0:
			rules = append(rules, fmt.Sprintf(`{"when": {"on": "every", "seconds": 0.5}, "if": [{"is": "only_in", "zone": "z%d"}, {"is": "round_on"}],
				"then": [{"do": "points", "who": "team", "by": 1}, {"do": "counter", "counter": "c1", "change": "add", "by": 1}]}`, z))
		case 1:
			rules = append(rules, fmt.Sprintf(`{"when": {"on": "enter", "zone": "z%d"}, "if": [{"is": "score", "who": "team", "than": "above", "value": 1}],
				"then": [{"do": "points", "who": "player", "by": 1}, {"do": "counter", "counter": "c0", "change": "add", "by": 1}]}`, z))
		default:
			rules = append(rules, fmt.Sprintf(`{"when": {"on": "leave", "zone": "z%d"}, "then": [{"do": "points", "who": "everyone", "by": 1}]}`, z))
		}
	}
	placed = append(placed, `{"kind": "pickup", "name": "coins", "position": [0, 0, 6], "settings": {"respawn": 1}}`)
	return buildGame(t, `{"teams": `+teams+`, "round": {"seconds": 3600, "players": 4, "wait": 0}, "counters": [`+
		strings.Join(counters, ",")+`], "rules": [`+strings.Join(rules, ",")+`]}`, "["+strings.Join(placed, ",")+"]")
}

// playBusy runs a round with n players walking through the zones, tick by
// tick, and gives the engine after ticks of them.
func playBusy(t testing.TB, p *logic.Program, n, ticks int) *logic.Engine {
	t.Helper()
	e := logic.NewEngine(p, logic.Options{Seed: 1})
	now := time.Duration(0)
	e.Start(now)
	for i := range n {
		e.Join(uint32(i+1), fmt.Sprintf("key-%d", i), fmt.Sprintf("p%d", i))
		now += 50 * time.Millisecond
		e.Tick(now)
	}
	for k := range ticks {
		now += 50 * time.Millisecond
		for i := range n {
			a := float64(k)/40 + float64(i)
			e.Move(uint32(i+1), [3]float64{12 * math.Sin(a), 0, 3 * math.Cos(a)})
		}
		e.Tick(now)
		e.TakeEffects()
		e.TakeChanges()
		if errs := e.TakeErrors(); len(errs) > 0 {
			t.Fatalf("tick %d: %s", k, strings.Join(errs, "; "))
		}
	}
	return e
}

// TestFullRoomPlaysAGame: a room far past a game's usual size starts rounds
// without running out of actions for a tick, which would stop its rules.
func TestFullRoomPlaysAGame(t *testing.T) {
	e := playBusy(t, busyGame(t), 64, 400)
	if why := e.Paused(); why != "" {
		t.Fatalf("the rules stopped: %s", why)
	}
}

// BenchmarkGameTick is a tick of a game at its limits with 16 players who
// walk all the time. It should stay under 0.2 ms.
func BenchmarkGameTick(b *testing.B) {
	p := busyGame(b)
	b.ResetTimer()
	playBusy(b, p, 16, b.N)
}
