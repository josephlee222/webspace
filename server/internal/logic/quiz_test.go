//go:build samples

package logic

import (
	"encoding/json"
	"os"
	"strings"
	"testing"
	"time"
)

// The quiz sample (samples/quiz, v0.2 M11-B) keeps every answer on the
// server until the reveal: no app is sent the right answer, anyone's pick
// but its own, the points a pick earns or a changed score while a question
// is open. Messages are split as the room splits them (internal/room
// logic.go): the public changes to everyone, each player's personal panes
// to that player alone, and Full(id) to an app that joins.
//
// It reads samples/, so it carries the `samples` build tag: the samples
// workflow runs it (`build.py test samples`), the server's `go test` doesn't.
func TestSampleQuizSendsNoAnswerBeforeTheReveal(t *testing.T) {
	dir := "../../../samples/quiz"
	if _, err := os.Stat(dir + "/logic.json"); err != nil {
		t.Fatalf("samples/quiz/logic.json is committed with the sample: %v", err)
	}
	p, problems := Load(os.DirFS(dir), "logic.json")
	if p == nil || len(problems) > 0 {
		t.Fatalf("quiz logic: %s", strings.Join(problems, "\n"))
	}
	e := NewEngine(p, Options{Seed: 3})
	now := time.Duration(0)
	e.Start(now)
	e.Tick(now)
	ids := []uint32{1, 2, 3}
	for _, id := range ids {
		e.Join(id, "key-"+string(rune('a'+id)), "player")
	}
	// sent[id]: every message (JSON) that player's app got this question.
	sent := map[uint32][]string{}
	var changes []*Changes // the public parts, for structural checks
	deliver := func() {
		ch := e.TakeChanges()
		if ch == nil {
			return
		}
		personal := ch.Personal
		ch.Personal = nil
		pub, _ := json.Marshal(ch)
		changes = append(changes, ch)
		for _, id := range ids {
			own, _ := json.Marshal(personal[id])
			sent[id] = append(sent[id], string(pub)+string(own))
		}
	}
	tick := func(d time.Duration) {
		for end := now + d; now < end; {
			now += 50 * time.Millisecond
			e.Tick(now)
			deliver()
		}
	}
	state := func() string { return e.states[0] }
	private := func(name string) string {
		s, _ := e.vars[p.varIndex[name]].Text()
		return s
	}

	e.Move(1, [3]float64{0, 0, 6})
	tick(100 * time.Millisecond)
	if err := e.Interact(1, "start", -1); err != nil {
		t.Fatalf("start: %v", err)
	}
	tick(5050 * time.Millisecond)
	for round := 1; round <= 8; round++ {
		if state() != "asking" {
			t.Fatalf("round %d: state %s, want asking", round, state())
		}
		sent = map[uint32][]string{}
		changes = nil
		right := private("correct")
		wrong := map[string]string{"a": "b", "b": "c", "c": "d", "d": "a"}[right]
		picks := map[uint32]string{1: right, 2: wrong}
		if round%2 == 0 {
			picks[3] = right // odd rounds: player 3 never answers, so the timer ends them
		}
		for _, id := range ids {
			tick(time.Second)
			if v, ok := picks[id]; ok {
				if err := e.PaneButton(id, "answer", "answer", v); err != nil {
					t.Fatalf("round %d: player %d's pick: %v", round, id, err)
				}
			}
		}
		if round == 3 {
			// An app joining mid-question gets the whole state: still no answer.
			e.Join(4, "key-late", "late")
			serverOnly(t, e.Full(4))
			full, _ := json.Marshal(e.Full(4))
			sent[4] = append(sent[4], string(full))
			if !strings.Contains(string(full), `"picked":""`) {
				t.Errorf("a late joiner gets their own answer sheet: %s", full)
			}
		}
		if state() == "reveal" {
			deliver() // the last pick ended it
		}
		for state() != "reveal" {
			if now > 10*time.Minute {
				t.Fatal("no reveal")
			}
			tick(50 * time.Millisecond) // the timer ends it
		}
		// Up to the reveal nothing sent may tell the answer. The reveal's own
		// changes are the last message: leave it out of the checks.
		last := len(changes) - 1
		for id, msgs := range sent {
			if id <= uint32(len(ids)) { // a playing app's last message is the reveal
				msgs = msgs[:len(msgs)-1]
			}
			for _, m := range msgs {
				if strings.Contains(m, `"correct":"`+right+`"`) {
					t.Errorf("round %d: player %d was sent the answer before the reveal: %s", round, id, m)
				}
				for other, pick := range picks {
					if other != id && pick != picks[id] && strings.Contains(m, `"picked":"`+pick+`"`) {
						t.Errorf("round %d: player %d was sent player %d's pick: %s", round, id, other, m)
					}
				}
			}
		}
		for _, ch := range changes[:last] {
			for id, vars := range ch.Players {
				if _, ok := vars["score"]; ok && id <= uint32(len(ids)) { // a joiner's own start is fine
					t.Errorf("round %d: player %d's score changed before the reveal", round, id)
				}
			}
			serverOnly(t, ch)
		}
		// The reveal tells it, so the checks above could have caught it.
		if !strings.Contains(sent[1][len(sent[1])-1], `"correct":"`+right+`"`) {
			t.Errorf("round %d: the reveal does not show the answer", round)
		}
		if round == 3 {
			ids = append(ids, 4)
		}
		tick(5 * time.Second)
	}
	if state() != "results" {
		t.Fatalf("after 8 questions: %s, want results", state())
	}
	score := func(id uint32) float64 {
		v, _ := e.byID[id].vars[p.pvarIndex["score"]].Num()
		return v
	}
	// Right after about a second, every time; never right; right on even
	// rounds after about 3 s (up to 1 000 points, 500 for being right).
	if got := score(1); got < 8*950 || got > 8*1000 {
		t.Errorf("player 1 scored %v, want 950 to 1000 a question", got)
	}
	if got := score(2); got != 0 {
		t.Errorf("player 2 (always wrong) scored %v", got)
	}
	if got := score(3); got < 4*900 || got > 4*950 {
		t.Errorf("player 3 scored %v, want 900 to 950 a question on four", got)
	}
}

// serverOnly fails if ch holds a private variable of the quiz.
func serverOnly(t *testing.T, ch *Changes) {
	t.Helper()
	for name := range ch.Vars {
		if name != "round" && name != "rounds" && name != "games" {
			t.Errorf("server-only variable %s was sent", name)
		}
	}
	for id, vars := range ch.Players {
		for name := range vars {
			if name != "score" && name != "last" {
				t.Errorf("player %d's server-only %s was sent", id, name)
			}
		}
	}
}
