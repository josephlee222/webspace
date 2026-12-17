package logic

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// Script is a wsd logic test script: steps played against a space's rules
// with fake players.
type Script struct {
	Seed   uint64 `json:"seed,omitempty"`    // default 1
	TickMs int    `json:"tick_ms,omitempty"` // default 50, like a room
	// AllowErrors keeps rule errors from failing the test.
	AllowErrors bool   `json:"allow_errors,omitempty"`
	Steps       []Step `json:"steps"`
}

// Step is one thing that happens. Exactly one of the action fields is set.
type Step struct {
	Join     string         `json:"join,omitempty"`
	Leave    string         `json:"leave,omitempty"`
	Move     string         `json:"move,omitempty"`
	To       *[3]float64    `json:"to,omitempty"`
	Interact string         `json:"interact,omitempty"`
	Press    string         `json:"press,omitempty"` // a pane
	Button   string         `json:"button,omitempty"`
	Value    string         `json:"value,omitempty"`
	Who      string         `json:"who,omitempty"`
	Wait     float64        `json:"wait,omitempty"` // seconds
	Expect   map[string]any `json:"expect,omitempty"`
	Note     string         `json:"note,omitempty"`
	Extra    map[string]any `json:"-"`
}

// RunScript plays script against p and writes what changed after each
// step to w. It returns how many expectations failed (rule errors count as
// failures unless the script allows them).
func RunScript(p *Program, script []byte, w io.Writer) (int, error) {
	var sc Script
	dec := json.NewDecoder(bytes.NewReader(script))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&sc); err != nil {
		return 0, fmt.Errorf("script: %v", err)
	}
	if sc.Seed == 0 {
		sc.Seed = 1
	}
	if sc.TickMs <= 0 {
		sc.TickMs = 50
	}
	r := &runner{p: p, w: w, ids: map[string]uint32{}, names: map[uint32]string{},
		tick: time.Duration(sc.TickMs) * time.Millisecond, allowErrors: sc.AllowErrors}
	r.e = NewEngine(p, Options{Seed: sc.Seed})
	r.e.Start(0)
	r.e.Tick(0)
	r.report("#0 start")
	for i, st := range sc.Steps {
		label, err := r.step(st)
		if err != nil {
			return r.failures, fmt.Errorf("step %d: %v", i+1, err)
		}
		r.report(fmt.Sprintf("#%d %s", i+1, label))
	}
	if r.failures == 0 {
		fmt.Fprintln(w, "ok")
	} else {
		fmt.Fprintf(w, "FAILED: %d\n", r.failures)
	}
	return r.failures, nil
}

type runner struct {
	p           *Program
	e           *Engine
	w           io.Writer
	ids         map[string]uint32
	names       map[uint32]string
	nextID      uint32
	now         time.Duration
	tick        time.Duration
	last        map[string]string
	failures    int
	allowErrors bool
	lines       []string
}

func (r *runner) id(name string) (uint32, error) {
	id, ok := r.ids[name]
	if !ok {
		return 0, fmt.Errorf("%q has not joined", name)
	}
	return id, nil
}

func (r *runner) step(st Step) (string, error) {
	r.lines = nil
	switch {
	case st.Join != "":
		if _, ok := r.ids[st.Join]; ok {
			return "", fmt.Errorf("%q joined twice", st.Join)
		}
		r.nextID++
		r.ids[st.Join] = r.nextID
		r.names[r.nextID] = st.Join
		r.e.Join(r.nextID, "key-"+st.Join, st.Join)
		r.e.Tick(r.now)
		return "join " + st.Join, nil
	case st.Leave != "":
		id, err := r.id(st.Leave)
		if err != nil {
			return "", err
		}
		r.e.Leave(id)
		delete(r.ids, st.Leave)
		r.e.Tick(r.now)
		return "leave " + st.Leave, nil
	case st.Move != "":
		id, err := r.id(st.Move)
		if err != nil {
			return "", err
		}
		if st.To == nil {
			return "", errors.New("move needs to: [x, y, z]")
		}
		r.e.Move(id, *st.To)
		r.e.Tick(r.now)
		return fmt.Sprintf("move %s to %s", st.Move, vec(*st.To)), nil
	case st.Interact != "":
		id, err := r.id(st.Who)
		if err != nil {
			return "", err
		}
		label := fmt.Sprintf("interact %s who=%s", st.Interact, st.Who)
		if err := r.e.Interact(id, st.Interact); err != nil {
			r.lines = append(r.lines, "refused: "+err.Error())
		}
		return label, nil
	case st.Press != "":
		id, err := r.id(st.Who)
		if err != nil {
			return "", err
		}
		label := fmt.Sprintf("press %s.%s", st.Press, st.Button)
		if st.Value != "" {
			label += " value=" + st.Value
		}
		label += " who=" + st.Who
		if err := r.e.PaneButton(id, st.Press, st.Button, st.Value); err != nil {
			r.lines = append(r.lines, "refused: "+err.Error())
		}
		return label, nil
	case st.Wait > 0:
		end := r.now + time.Duration(st.Wait*float64(time.Second))
		for r.now < end {
			r.now = min(r.now+r.tick, end)
			r.e.Tick(r.now)
		}
		return fmt.Sprintf("wait %gs (now %s)", st.Wait, fmtMs(r.now)), nil
	case st.Expect != nil:
		return r.expect(st)
	case st.Note != "":
		return "note: " + st.Note, nil
	}
	return "", errors.New("step does nothing (join, leave, move, interact, press, wait, expect or note)")
}

func (r *runner) expect(st Step) (string, error) {
	s := &scope{e: r.e, ev: &event{kind: "expect"}}
	label := "expect"
	if st.Who != "" {
		id, err := r.id(st.Who)
		if err != nil {
			return "", err
		}
		s.player = r.e.byID[id]
		label += " who=" + st.Who
	}
	for _, k := range sortedKeys(st.Expect) {
		want, err := expr.FromJSON(st.Expect[k], expr.Limits{})
		if err != nil {
			return "", fmt.Errorf("expect %s: %v", k, err)
		}
		x, err := expr.Compile(k, allFuncs)
		if err != nil {
			return "", fmt.Errorf("expect %q: %v", k, err)
		}
		got, err := x.Eval(s)
		if err != nil {
			r.failures++
			r.lines = append(r.lines, fmt.Sprintf("FAIL %s: %v", k, err))
			continue
		}
		if !expr.Equal(got, want) {
			r.failures++
			gj, _ := got.MarshalJSON()
			wj, _ := want.MarshalJSON()
			r.lines = append(r.lines, fmt.Sprintf("FAIL %s: got %s, want %s", k, gj, wj))
		} else {
			wj, _ := want.MarshalJSON()
			r.lines = append(r.lines, fmt.Sprintf("pass %s == %s", k, wj))
		}
	}
	return label, nil
}

// report prints the step and everything that changed since the last one.
func (r *runner) report(label string) {
	fmt.Fprintln(r.w, label)
	for _, l := range r.lines {
		fmt.Fprintln(r.w, "   "+l)
	}
	cur := r.flatten()
	for _, k := range sortedKeys(cur) {
		if old, ok := r.last[k]; !ok || old != cur[k] {
			fmt.Fprintf(r.w, "   %s = %s\n", k, cur[k])
		}
	}
	for _, k := range sortedKeys(r.last) {
		if _, ok := cur[k]; !ok {
			fmt.Fprintf(r.w, "   %s removed\n", k)
		}
	}
	r.last = cur
	for _, ef := range r.e.TakeEffects() {
		to := "everyone"
		if ef.To != 0 {
			to = r.names[ef.To]
		}
		switch ef.Kind {
		case "toast", "chat":
			fmt.Fprintf(r.w, "   %s to %s: %q\n", ef.Kind, to, ef.Text)
		case "portal":
			fmt.Fprintf(r.w, "   portal to %s: %s %q\n", to, ef.URL, ef.Text)
		default:
			fmt.Fprintf(r.w, "   %s to %s: %s\n", ef.Kind, to, ef.Name)
		}
	}
	for _, msg := range r.e.TakeErrors() {
		fmt.Fprintf(r.w, "   error: %s\n", msg)
		if !r.allowErrors {
			r.failures++
		}
	}
	if p := r.e.Paused(); p != "" && r.last["paused"] == "" {
		r.failures++
	}
	r.e.TakeChanges() // keep the change set small; the test prints full state
}

// flatten lists all state, private variables included, as key -> JSON.
func (r *runner) flatten() map[string]string {
	e := r.e
	out := map[string]string{}
	js := func(v any) string {
		b, _ := json.Marshal(v)
		return string(b)
	}
	for i, v := range e.p.vars {
		key := "vars." + v.name
		if v.private {
			key = "private." + v.name
		}
		out[key] = js(e.vars[i])
	}
	for _, pl := range e.players {
		for i, v := range e.p.pvars {
			out["players."+pl.name+"."+v.name] = js(pl.vars[i])
		}
		for n, ps := range pl.personal {
			out["personal."+pl.name+"."+n] = js(ps)
		}
		if pl.zones != 0 {
			var zs []string
			for i, z := range e.p.zones {
				if pl.zones&(1<<i) != 0 {
					zs = append(zs, z.name)
				}
			}
			out["players."+pl.name+".zones"] = strings.Join(zs, ",")
		}
	}
	for i, m := range e.p.machines {
		out["state."+m.name] = e.states[i]
	}
	for i, n := range e.p.timers {
		if e.timers[i].running {
			out["timer."+n] = "ends " + fmtMs(e.timers[i].end)
		}
	}
	for n, t := range e.things {
		out["thing."+n] = js(t)
	}
	for n, l := range e.lights {
		out["light."+n] = js(l)
	}
	for n, ps := range e.panes {
		out["pane."+n] = js(ps)
	}
	if e.paused != "" {
		out["paused"] = e.paused
	}
	return out
}

func vec(v [3]float64) string {
	parts := make([]string, 3)
	for i, x := range v {
		parts[i] = expr.FormatNum(x)
	}
	return "[" + strings.Join(parts, ", ") + "]"
}
