package saved

import (
	"encoding/json"
	"errors"
	"math/rand/v2"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/store"
)

const public = `{"format": "webspace-logic/1", "interactables": {"button": {"at": [0,0,0]}}}`

func program(t *testing.T, body string) *logic.Program {
	t.Helper()
	p, problems := logic.LoadBytes([]byte(public), []byte(`{"format": "webspace-rules/1", `+body+`}`), nil)
	if len(problems) > 0 {
		t.Fatalf("problems: %s", strings.Join(problems, "\n"))
	}
	return p
}

const counter = `"vars": {"count": 0, "other": 0}, "player_vars": {"coins": 0, "name_tag": ""},
  "saved": ["count", "coins"],
  "rules": [
    {"when": "interact", "target": "button", "do": [{"add": "count"}, {"add_player": "coins"}, {"add": "other"}]},
    {"when": "var.changed", "var": "count", "do": [{"add": "other", "by": 100}]}
  ]`

type clock struct{ t time.Time }

func (c *clock) now() time.Time { return c.t }

func newReg(st store.Store, c *clock) *Registry {
	if _, mem := st.(*store.Memory); mem {
		st = noClose{st}
	}
	return New(Config{Path: "test.db", NoLoop: true, Now: c.now, Open: func() (store.Store, error) { return st, nil }})
}

type room struct {
	link *Link
	e    *logic.Engine
}

func open(t *testing.T, r *Registry, p *logic.Program) *room {
	t.Helper()
	l, err := r.Attach("/farm", p)
	if err != nil || l == nil {
		t.Fatalf("attach: %v %v", l, err)
	}
	e := logic.NewEngine(p, logic.Options{Seed: 1, Saved: l})
	e.Start(0)
	return &room{l, e}
}

func (rm *room) press(t *testing.T, id uint32) {
	t.Helper()
	rm.e.Move(id, [3]float64{0, 0, 0})
	if err := rm.e.Interact(id, "button", -1); err != nil {
		t.Fatal(err)
	}
}

func roomVar(e *logic.Engine, name string) string {
	return asJSON(e.Debug()["vars"], "", name)
}

func asJSON(m any, who, name string) string {
	b, _ := json.Marshal(m)
	if who != "" {
		var all map[string]map[string]any
		_ = json.Unmarshal(b, &all)
		out, _ := json.Marshal(all[who][name])
		return string(out)
	}
	var all map[string]any
	_ = json.Unmarshal(b, &all)
	out, _ := json.Marshal(all[name])
	return string(out)
}

func playerVar(e *logic.Engine, who, name string) string {
	return asJSON(e.Debug()["players"], who, name)
}

func TestSavedSurvivesRestart(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(1_000_000, 0)}
	p := program(t, counter)
	r := newReg(st, c)
	rm := open(t, r, p)
	rm.e.Join(1, "keyA", "Ann")
	rm.press(t, 1)
	rm.press(t, 1)
	if got := roomVar(rm.e, "count"); got != "2" {
		t.Fatalf("count = %s", got)
	}
	rm.e.Leave(1)
	if err := r.Close(); err != nil { // wsd shutting down
		t.Fatal(err)
	}

	r = newReg(st, c)
	rm = open(t, r, p)
	if got := roomVar(rm.e, "count"); got != "2" {
		t.Fatalf("count after restart = %s", got)
	}
	if got := roomVar(rm.e, "other"); got != "0" {
		t.Fatalf("unsaved other after restart = %s", got)
	}
	rm.e.Join(5, "keyA", "Ann")
	if got := playerVar(rm.e, "Ann", "coins"); got != "2" {
		t.Fatalf("coins after restart = %s", got)
	}
	rm.e.Join(6, "keyB", "Bo")
	if got := playerVar(rm.e, "Bo", "coins"); got != "0" {
		t.Fatalf("new player's coins = %s", got)
	}
	if !rm.link.Player("keyA", "Ann").Known {
		t.Fatal("keyA not known")
	}
	if rm.link.Player("keyZ", "Zed").Known {
		t.Fatal("keyZ known")
	}
	r.Close()
}

func TestInstancesShareRoomVars(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(1_000_000, 0)}
	p := program(t, counter)
	r := newReg(st, c)
	a, b := open(t, r, p), open(t, r, p)
	if a.link.Hub() != b.link.Hub() {
		t.Fatal("two hubs for one space")
	}
	a.e.Join(1, "keyA", "Ann")
	a.press(t, 1)
	if got := roomVar(b.e, "count"); got != "0" {
		t.Fatalf("b saw it before its tick: %s", got)
	}
	b.e.Tick(50 * time.Millisecond)
	if got := roomVar(b.e, "count"); got != "1" {
		t.Fatalf("b count = %s", got)
	}
	// var.changed fired in b too: other went up by 100 there.
	if got := roomVar(b.e, "other"); got != "100" {
		t.Fatalf("b other = %s (var.changed did not fire)", got)
	}
	a.e.Tick(50 * time.Millisecond)
	if got := roomVar(a.e, "other"); got != "101" {
		t.Fatalf("a other = %s (a got its own change back)", got)
	}
	ch := b.e.TakeChanges()
	if ch == nil || ch.Vars["count"].String() != "1" {
		t.Fatalf("b changes = %+v", ch)
	}
	a.link.Close()
	b.link.Close()
	if len(r.hubs) != 0 {
		t.Fatal("hub kept after its last room closed")
	}
	if raw, _ := st.Get(roomKey("/farm", "count")); string(raw) != "1" {
		t.Fatalf("stored count = %q (last room close must write)", raw)
	}
}

func TestLimits(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(1_000_000, 0)}
	p := program(t, `"vars": {"note": ""}, "player_vars": {"bag": []}, "saved": ["note", "bag"]`)
	r := newReg(st, c)
	rm := open(t, r, p)
	long := strings.Repeat("x", 900)
	var items []any
	for range 10 {
		items = append(items, long)
	}
	v, err := Decode(mustJSON(items))
	if err != nil {
		t.Fatal(err)
	}
	rm.link.Player("k", "K")
	if err := rm.link.SetPlayer("k", "bag", v); err != ErrPlayerFull {
		t.Fatalf("9 KB player = %v", err)
	}
	r.cfg.MaxMB = 0 // nothing fits
	small, _ := Decode([]byte(`["a"]`))
	if err := rm.link.SetPlayer("new", "bag", small); err != ErrSpaceFull {
		t.Fatalf("full space = %v", err)
	}
	r.Close()
}

func mustJSON(v any) []byte {
	b, _ := json.Marshal(v)
	return b
}

func TestKindChangeAndRename(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(1_000_000, 0)}
	_ = st.Batch([]store.Op{
		store.Put(roomKey("/farm", "count"), []byte(`"seven"`)), // was text, now a number
		store.Put(roomKey("/farm", "gold"), []byte(`42`)),       // renamed to coins_total
		store.Put(playerKey("/farm", logic.KeyID("k")), []byte(`{"name":"K","seen":1000000,"vars":{"money":9,"coins":"x"}}`)),
	})
	p := program(t, `"vars": {"count": 0, "coins_total": 0}, "player_vars": {"coins": 0, "cash": 0},
	  "saved": ["count", "coins_total", "coins", "cash"], "saved_renames": {"gold": "coins_total", "money": "cash"}`)
	r := newReg(st, c)
	rm := open(t, r, p)
	if got := roomVar(rm.e, "count"); got != "0" {
		t.Fatalf("count of the wrong kind = %s, want the start value", got)
	}
	if got := roomVar(rm.e, "coins_total"); got != "42" {
		t.Fatalf("renamed = %s", got)
	}
	rm.e.Join(1, "k", "K")
	if got := playerVar(rm.e, "K", "cash"); got != "9" {
		t.Fatalf("renamed player var = %s", got)
	}
	if got := playerVar(rm.e, "K", "coins"); got != "0" {
		t.Fatalf("player var of the wrong kind = %s", got)
	}
	rm.e.Leave(1)
	r.Close()
	if raw, _ := st.Get(roomKey("/farm", "gold")); raw != nil {
		t.Fatalf("old name still stored: %s", raw)
	}
	if raw, _ := st.Get(roomKey("/farm", "coins_total")); string(raw) != "42" {
		t.Fatalf("new name stored %q", raw)
	}
	raw, _ := st.Get(playerKey("/farm", logic.KeyID("k")))
	if !strings.Contains(string(raw), `"cash":9`) || strings.Contains(string(raw), "money") {
		t.Fatalf("player stored %s", raw)
	}
}

func TestPrune(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(100*86400, 0)}
	_ = st.Batch([]store.Op{
		store.Put(playerKey("/farm", "old"), []byte(`{"name":"Old","seen":`+itoa(50*86400)+`,"vars":{}}`)),
		store.Put(playerKey("/farm", "recent"), []byte(`{"name":"New","seen":`+itoa(95*86400)+`,"vars":{}}`)),
		store.Put(playerKey("/other", "old"), []byte(`{"name":"Old","seen":1,"vars":{}}`)),
	})
	p := program(t, `"player_vars": {"coins": 0}, "saved": ["coins"], "saved_keep_days": 30`)
	r := newReg(st, c)
	rm := open(t, r, p)
	if _, n := rm.link.Hub().Usage(); n != 2 {
		t.Fatalf("players = %d", n)
	}
	r.Prune()
	if raw, _ := st.Get(playerKey("/farm", "old")); raw != nil {
		t.Fatal("old player kept")
	}
	if raw, _ := st.Get(playerKey("/farm", "recent")); raw == nil {
		t.Fatal("recent player pruned")
	}
	if raw, _ := st.Get(playerKey("/other", "old")); raw == nil {
		t.Fatal("pruned another space (not open)")
	}
	if _, n := rm.link.Hub().Usage(); n != 1 {
		t.Fatalf("players after prune = %d", n)
	}
	r.Close()
}

func itoa(n int) string { b, _ := json.Marshal(n); return string(b) }

func TestNothingSavedNoStore(t *testing.T) {
	opened := false
	r := New(Config{NoLoop: true, Open: func() (store.Store, error) { opened = true; return store.NewMemory(), nil }})
	l, err := r.Attach("/plaza", program(t, `"vars": {"x": 0}`))
	if l != nil || err != nil || opened {
		t.Fatalf("a space that saves nothing opened the store: %v %v %v", l, err, opened)
	}
	r.Close()
}

// The store survives random presses, writes, clean restarts and kills on
// a real file: after a kill, what was written by the last flush is there
// (wsd flushes every FlushEvery, so a kill loses at most that much), and
// the file always opens.
func TestRestartsAndKills(t *testing.T) {
	path := filepath.Join(t.TempDir(), "logic.db")
	p := program(t, counter)
	rng := rand.New(rand.NewPCG(3, 4))
	c := &clock{time.Unix(1_000_000, 0)}
	want := 0 // count as of the last write
	for round := range 40 {
		st, err := store.Open(path, false)
		if err != nil {
			t.Fatalf("round %d: %v", round, err)
		}
		r := newReg(st, c)
		rm := open(t, r, p)
		if got := roomVar(rm.e, "count"); got != itoa(want) {
			t.Fatalf("round %d: count = %s, want %d", round, got, want)
		}
		count := want
		rm.e.Join(1, "key", "P")
		for range rng.IntN(20) {
			rm.press(t, 1)
			count++
			if rng.IntN(4) == 0 {
				if err := r.Flush(); err != nil {
					t.Fatal(err)
				}
				want = count
			}
		}
		if rng.IntN(2) == 0 {
			rm.e.Leave(1)
			rm.link.Close()
			if err := r.Close(); err != nil {
				t.Fatal(err)
			}
			want = count
		} else {
			st.Close() // killed: nothing more is written
		}
	}
}

// A saved timer runs out in one room of the space: the one open longest.
func TestSavedTimerFiresOnce(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(1_000_000, 0)}
	p := program(t, `"vars": {"done": 0}, "timers": ["grow"], "saved": ["done", "grow"],
	  "rules": [
	    {"when": "interact", "target": "button", "do": [{"start_timer": "grow", "key": "player.key", "seconds": 1}]},
	    {"when": "timer.done", "timer": "grow", "do": [{"add": "done"}]}]`)
	r := newReg(st, c)
	open1 := func() *room {
		l, err := r.Attach("/farm", p)
		if err != nil {
			t.Fatal(err)
		}
		e := logic.NewEngine(p, logic.Options{Seed: 1, Saved: l, Wall: c.now})
		e.Start(0)
		return &room{l, e}
	}
	a, b := open1(), open1()
	b.e.Join(1, "k", "K")
	b.press(t, 1) // started in b, which is not the leader
	a.e.Tick(100 * time.Millisecond)
	if got := asJSON(a.e.Debug()["timers"], "", "grow["+logic.KeyID("k")+"]"); got != "1" { // the wall clock stood still
		t.Fatalf("a's copy of the timer: %s", got)
	}
	c.t = c.t.Add(2 * time.Second)
	b.e.Tick(2 * time.Second)
	if got := roomVar(b.e, "done"); got != "0" {
		t.Fatalf("b fired a saved timer: done = %s", got)
	}
	a.e.Tick(2 * time.Second)
	b.e.Tick(2050 * time.Millisecond)
	if got := roomVar(a.e, "done") + roomVar(b.e, "done"); got != "11" {
		t.Fatalf("done a+b = %s, want 1 in each (fired once, shared)", got)
	}
	if got := asJSON(b.e.Debug()["timers"], "", "grow["+logic.KeyID("k")+"]"); got != "null" {
		t.Fatalf("b still has the timer: %s", got)
	}
	a.link.Close()
	b.link.Close()
	if raw, _ := st.Get(timerKey("/farm", "grow")); raw != nil {
		t.Fatalf("stored timers %s", raw)
	}
	r.Close()
}

// v0.3 M18: a prop set named in saved keeps its items across restarts, and
// rooms of the space share them.
func TestSavedSetsSurviveAndShare(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(1_000_000, 0)}
	pub := `{"format": "webspace-logic/1", "sets": {"plots": {"positions": [[0,0,0], [1,0,0], [2,0,0]],
	  "models": {"sign": "s.glb", "soil": "d.glb"}, "initial": "sign", "labels": ["For sale"],
	  "prompts": {"sign": "Buy"}}}}`
	rules := `{"format": "webspace-rules/1", "saved": ["plots"], "rules": [
	  {"when": "interact", "target": "plots", "do": [
	    {"set_item": "plots", "index": "event.index", "model": "'soil'", "label": "{{player.name}}"}]}]}`
	p, problems := logic.LoadBytes([]byte(pub), []byte(rules), nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	r := newReg(st, c)
	a, b := open(t, r, p), open(t, r, p)
	a.e.Join(1, "keyA", "Ann")
	a.e.Move(1, [3]float64{0, 0, 0})
	if err := a.e.Interact(1, "plots", 0); err != nil {
		t.Fatal(err)
	}
	b.e.TakeChanges()
	b.e.Tick(50 * time.Millisecond)
	ch := b.e.TakeChanges()
	if ch == nil || ch.Sets["plots"][0] != (logic.SetItem{Model: "soil", Label: "Ann"}) {
		t.Fatalf("b's changes = %+v", ch)
	}
	a.link.Close()
	b.link.Close()
	if err := r.Close(); err != nil {
		t.Fatal(err)
	}
	if raw, _ := st.Get(roomKey("/farm", logic.SavedSetName("plots"))); string(raw) != `{"0":{"label":"Ann","model":"soil"}}` {
		t.Fatalf("stored = %s (only items that differ from the start)", raw)
	}

	r = newReg(st, c)
	rm := open(t, r, p)
	full := rm.e.Full(0).Sets["plots"]
	if full[0] != (logic.SetItem{Model: "soil", Label: "Ann"}) || full[1] != (logic.SetItem{Model: "sign"}) {
		t.Fatalf("after restart: %+v", full)
	}
	r.Close()

	_, problems = logic.LoadBytes([]byte(pub), []byte(`{"format": "webspace-rules/1", "vars": {"plots": 0},
	  "saved": ["plots"]}`), nil)
	if !strings.Contains(strings.Join(problems, "\n"), "a prop set and a variable") {
		t.Fatalf("ambiguous saved name: %v", problems)
	}
}

// OpenError reports a store that would not open, without opening one.
func TestOpenError(t *testing.T) {
	opened := 0
	fail := errors.New("locked by another wsd")
	r := New(Config{NoLoop: true, Open: func() (store.Store, error) { opened++; return nil, fail }})
	if r.OpenError() != nil || opened != 0 {
		t.Fatal("asking opened the store")
	}
	if _, err := r.Store(); err == nil {
		t.Fatal("want the open error")
	}
	if !errors.Is(r.OpenError(), fail) {
		t.Fatalf("OpenError = %v", r.OpenError())
	}
}
