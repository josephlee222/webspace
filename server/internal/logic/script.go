package logic

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// Script is a wsd logic test script: steps played against a space's rules
// with fake players.
type Script struct {
	Seed   uint64 `json:"seed,omitempty"`    // default 1
	TickMs int    `json:"tick_ms,omitempty"` // default 50, like a room
	// Start is the wall clock when the script starts (RFC 3339); default
	// DefaultScriptStart.
	Start string `json:"start,omitempty"`
	// AllowErrors keeps rule errors from failing the test.
	AllowErrors bool   `json:"allow_errors,omitempty"`
	Steps       []Step `json:"steps"`
}

// Step is one thing that happens. Exactly one of the action fields is set.
type Step struct {
	Join string `json:"join,omitempty"`
	// Role is a player's role (player.role): with Join, the one they come
	// with; alone, with Who, a change ("owner", "moderator" or "none").
	Role     string      `json:"role,omitempty"`
	Leave    string      `json:"leave,omitempty"`
	Move     string      `json:"move,omitempty"`
	To       *[3]float64 `json:"to,omitempty"`
	Interact string      `json:"interact,omitempty"`
	// Index is the item of a prop set Interact presses.
	Index *int   `json:"index,omitempty"`
	Press string `json:"press,omitempty"` // a pane
	// Build places blocks on a canvas: Place lists [x, y, z, colour] cells
	// (colour 0 erases), sent 64 to a message like an app does.
	Build  string       `json:"build,omitempty"`
	Place  [][4]float64 `json:"place,omitempty"`
	Button string       `json:"button,omitempty"`
	Value  string       `json:"value,omitempty"`
	Who    string       `json:"who,omitempty"`
	Wait   float64      `json:"wait,omitempty"` // seconds
	// WaitArrive ticks until the NPC stops walking (at most Max seconds,
	// default 60; still walking then is a failure).
	WaitArrive string  `json:"wait_arrive,omitempty"`
	Max        float64 `json:"max,omitempty"`
	// Restart stops the server (everyone leaves, saved data is written)
	// and starts it again; players join again by name.
	Restart bool `json:"restart,omitempty"`
	// Clock moves the wall clock (now(), today(), saved timers) by this
	// many seconds without the room clock: time passing while the server
	// is off, or a jump past midnight.
	Clock float64 `json:"clock,omitempty"`
	// Instance switches to room instance N (from 1; opened if new): later
	// joins go there. Instances share saved room variables.
	Instance int            `json:"instance,omitempty"`
	Expect   map[string]any `json:"expect,omitempty"`
	Note     string         `json:"note,omitempty"`
	Extra    map[string]any `json:"-"`
}

// DefaultScriptStart is a script's wall clock at its start.
const DefaultScriptStart = "2026-01-01T09:00:00Z"

// MaxScriptInstances bounds the instance step.
const MaxScriptInstances = 8

// ScriptStore keeps saved data for wsd logic test (package saved gives one
// in memory).
type ScriptStore interface {
	// Attach links a room opening to the space's saved data.
	Attach(p *Program) (Saved, error)
	// Detach closes a room's link.
	Detach(Saved)
	// Restart writes everything, as wsd does on shutdown, and opens the
	// store again over the same data.
	Restart() error
	// Read writes what is pending and returns a stored value: a room
	// variable (key "") or a player's, by the player's key.
	Read(key, name string) (expr.Value, bool, error)
}

// ScriptOptions add to RunScript.
type ScriptOptions struct {
	// NewStore makes the saved data store, on the script's wall clock.
	// Without it, saved variables last as long as a room.
	NewStore func(wall func() time.Time) ScriptStore
}

// RunScript plays script against p and writes what changed after each
// step to w. It returns how many expectations failed (rule errors count as
// failures unless the script allows them).
func RunScript(p *Program, script []byte, w io.Writer) (int, error) {
	return RunScriptWith(p, script, w, ScriptOptions{})
}

// RunScriptWith is RunScript with a store for saved data.
func RunScriptWith(p *Program, script []byte, w io.Writer, opts ScriptOptions) (int, error) {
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
	if sc.Start == "" {
		sc.Start = DefaultScriptStart
	}
	start, err := time.Parse(time.RFC3339, sc.Start)
	if err != nil {
		return 0, fmt.Errorf("script: start: %v", err)
	}
	r := &runner{p: p, w: w, ids: map[string]uint32{}, names: map[uint32]string{}, at: map[string]int{},
		roles: map[string]string{},
		tick:  time.Duration(sc.TickMs) * time.Millisecond, allowErrors: sc.AllowErrors, seed: sc.Seed, start: start}
	if opts.NewStore != nil && p.HasSaved() {
		r.store = opts.NewStore(r.wall)
	}
	if err := r.open(); err != nil {
		return 0, err
	}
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
	e           *Engine   // the current instance
	rooms       []*Engine // instances, from 1
	links       []Saved
	cur         int
	at          map[string]int // player -> room index
	store       ScriptStore
	seed        uint64
	start       time.Time
	skew        time.Duration
	w           io.Writer
	ids         map[string]uint32
	names       map[uint32]string
	nextID      uint32
	seq         uint32 // Build sequence numbers
	now         time.Duration
	tick        time.Duration
	last        map[string]string
	failures    int
	allowErrors bool
	lines       []string
	roles       map[string]string // key -> role (Step.Role)
}

// wall is the script's wall clock: its start, plus room time, plus clock
// steps.
func (r *runner) wall() time.Time { return r.start.Add(r.now + r.skew) }

// open opens the next instance and makes it current.
func (r *runner) open() error {
	if len(r.rooms) >= MaxScriptInstances {
		return fmt.Errorf("more than %d instances", MaxScriptInstances)
	}
	opts := Options{Seed: r.seed + uint64(len(r.rooms)), Wall: r.wall,
		Role: func(key string) string { return r.roles[key] }}
	if r.store != nil {
		link, err := r.store.Attach(r.p)
		if err != nil {
			return err
		}
		opts.Saved = link
	}
	e := NewEngine(r.p, opts)
	e.Start(r.now)
	e.Tick(r.now)
	r.rooms = append(r.rooms, e)
	r.links = append(r.links, opts.Saved)
	r.cur = len(r.rooms) - 1
	r.e = e
	return nil
}

// tickAll advances every instance to the room clock.
func (r *runner) tickAll() {
	for _, e := range r.rooms {
		e.Tick(r.now)
	}
}

func (r *runner) id(name string) (uint32, error) {
	id, ok := r.ids[name]
	if !ok {
		return 0, fmt.Errorf("%q has not joined", name)
	}
	return id, nil
}

// engineOf is the instance player name is in.
func (r *runner) engineOf(name string) *Engine { return r.rooms[r.at[name]] }

// restart stops every instance (players leave), writes saved data and
// opens instance 1 again.
func (r *runner) restart() error {
	for i, e := range r.rooms {
		for _, id := range e.playerIDs() {
			e.Leave(id)
		}
		if r.store != nil && r.links[i] != nil {
			r.store.Detach(r.links[i])
		}
	}
	r.flushEffects()
	if r.store != nil {
		if err := r.store.Restart(); err != nil {
			return err
		}
	}
	r.rooms, r.links = nil, nil
	r.ids, r.at = map[string]uint32{}, map[string]int{}
	return r.open()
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
		r.at[st.Join] = r.cur
		if err := r.setRole(st.Join, st.Role); err != nil {
			return "", err
		}
		r.e.Join(r.nextID, ScriptKey(st.Join), st.Join)
		r.tickAll()
		label := "join " + st.Join
		if st.Role != "" {
			label += " as " + st.Role
		}
		if len(r.rooms) > 1 {
			label += fmt.Sprintf(" (instance %d)", r.cur+1)
		}
		return label, nil
	case st.Role != "":
		if _, err := r.id(st.Who); err != nil {
			return "", err
		}
		if err := r.setRole(st.Who, st.Role); err != nil {
			return "", err
		}
		r.tickAll()
		return fmt.Sprintf("role %s who=%s", st.Role, st.Who), nil
	case st.Leave != "":
		id, err := r.id(st.Leave)
		if err != nil {
			return "", err
		}
		r.engineOf(st.Leave).Leave(id)
		delete(r.ids, st.Leave)
		r.tickAll()
		return "leave " + st.Leave, nil
	case st.Move != "":
		id, err := r.id(st.Move)
		if err != nil {
			return "", err
		}
		if st.To == nil {
			return "", errors.New("move needs to: [x, y, z]")
		}
		r.engineOf(st.Move).Move(id, *st.To)
		r.tickAll()
		return fmt.Sprintf("move %s to %s", st.Move, vec(*st.To)), nil
	case st.Restart:
		if err := r.restart(); err != nil {
			return "", err
		}
		return "restart", nil
	case st.Clock != 0:
		r.skew += time.Duration(st.Clock * float64(time.Second))
		r.tickAll()
		return fmt.Sprintf("clock %+gs (wall %s)", st.Clock, r.wall().UTC().Format(time.RFC3339)), nil
	case st.Instance != 0:
		if st.Instance < 1 || st.Instance > len(r.rooms)+1 {
			return "", fmt.Errorf("instance %d: open %d first", st.Instance, len(r.rooms)+1)
		}
		if st.Instance == len(r.rooms)+1 {
			if err := r.open(); err != nil {
				return "", err
			}
		}
		r.cur = st.Instance - 1
		r.e = r.rooms[r.cur]
		return fmt.Sprintf("instance %d", st.Instance), nil
	case st.Interact != "":
		id, err := r.id(st.Who)
		if err != nil {
			return "", err
		}
		label := fmt.Sprintf("interact %s who=%s", st.Interact, st.Who)
		index := -1
		if st.Index != nil {
			index = *st.Index
			label = fmt.Sprintf("interact %s[%d] who=%s", st.Interact, index, st.Who)
		}
		if err := r.engineOf(st.Who).Interact(id, st.Interact, index); err != nil {
			r.lines = append(r.lines, "refused: "+err.Error())
		}
		return label, nil
	case st.Build != "":
		return r.build(st)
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
		if err := r.engineOf(st.Who).PaneButton(id, st.Press, st.Button, st.Value); err != nil {
			r.lines = append(r.lines, "refused: "+err.Error())
		}
		return label, nil
	case st.Wait > 0:
		end := r.now + time.Duration(st.Wait*float64(time.Second))
		for r.now < end {
			r.now = min(r.now+r.tick, end)
			r.tickAll()
		}
		return fmt.Sprintf("wait %gs (now %s)", st.Wait, fmtMs(r.now)), nil
	case st.WaitArrive != "":
		return r.waitArrive(st)
	case st.Expect != nil:
		return r.expect(st)
	case st.Note != "":
		return "note: " + st.Note, nil
	}
	return "", errors.New("step does nothing (join, leave, move, interact, press, build, wait, wait_arrive, clock, " +
		"restart, instance, expect or note)")
}

// build sends a player's block edits, then ticks once so canvas.changed
// runs.
func (r *runner) build(st Step) (string, error) {
	id, err := r.id(st.Who)
	if err != nil {
		return "", err
	}
	e := r.engineOf(st.Who)
	def, ok := e.p.Public.Canvases[st.Build]
	if !ok {
		return "", fmt.Errorf("build: no canvas %q", st.Build)
	}
	edits := make([]Edit, 0, len(st.Place))
	for _, c := range st.Place {
		x, y, z := int(c[0]), int(c[1]), int(c[2])
		if x < 0 || y < 0 || z < 0 || x >= def.Size[0] || y >= def.Size[1] || z >= def.Size[2] || c[3] < 0 || c[3] > 255 {
			return "", fmt.Errorf("build: cell %v is outside %s %v or its colour is not 0-255", c, st.Build, def.Size)
		}
		edits = append(edits, Edit{Index: uint16(def.Index(x, y, z)), Colour: uint8(c[3])})
	}
	for i := 0; i < len(edits); i += contract.MaxBuildEdits {
		r.seq++
		if err := e.Build(id, st.Build, r.seq, EncodeEdits(edits[i:min(i+contract.MaxBuildEdits, len(edits))])); err != nil {
			r.lines = append(r.lines, "refused: "+err.Error())
		}
	}
	e.TakeCanvasBatches()
	r.tickAll()
	return fmt.Sprintf("build %s %d cells who=%s", st.Build, len(edits), st.Who), nil
}

// waitArrive ticks the rooms until the current instance's NPC stands still.
func (r *runner) waitArrive(st Step) (string, error) {
	limit := st.Max
	if limit <= 0 {
		limit = 60
	}
	start := r.now
	end := r.now + time.Duration(limit*float64(time.Second))
	for {
		busy, ok := r.e.NpcBusy(st.WaitArrive)
		if !ok {
			return "", fmt.Errorf("wait_arrive: no NPC %q", st.WaitArrive)
		}
		if !busy {
			break
		}
		if r.now >= end {
			r.failures++
			r.lines = append(r.lines, fmt.Sprintf("FAIL wait_arrive %s: still on its way after %gs", st.WaitArrive, limit))
			break
		}
		r.now = min(r.now+r.tick, end)
		r.tickAll()
	}
	return fmt.Sprintf("wait_arrive %s (%s, now %s)", st.WaitArrive, fmtMs(r.now-start), fmtMs(r.now)), nil
}

func (r *runner) expect(st Step) (string, error) {
	s := &scope{e: r.e, ev: &event{kind: "expect"}}
	label := "expect"
	if st.Who != "" {
		id, err := r.id(st.Who)
		if err != nil {
			return "", err
		}
		s.e = r.engineOf(st.Who)
		s.player = s.e.byID[id]
		label += " who=" + st.Who
	}
	for _, k := range sortedKeys(st.Expect) {
		want, err := expr.FromJSON(st.Expect[k], expr.Limits{})
		if err != nil {
			return "", fmt.Errorf("expect %s: %v", k, err)
		}
		var got expr.Value
		if strings.HasPrefix(k, "saved.") {
			got, err = r.readSaved(strings.TrimPrefix(k, "saved."))
		} else {
			var x *expr.Expr
			x, err = expr.Compile(k, allFuncs)
			if err != nil {
				return "", fmt.Errorf("expect %q: %v", k, err)
			}
			got, err = x.Eval(s)
		}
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

// ScriptKey is the key a script's player joins with.
func ScriptKey(name string) string { return "key-" + name }

// setRole gives the player named name a role ("" or "none" takes it away).
func (r *runner) setRole(name, role string) error {
	switch role {
	case "", "none":
		delete(r.roles, ScriptKey(name))
	case "owner", "moderator":
		r.roles[ScriptKey(name)] = role
	default:
		return fmt.Errorf("role %q: owner, moderator or none", role)
	}
	return nil
}

// readSaved reads "var" (a room variable) or "player.var" from the store.
func (r *runner) readSaved(path string) (expr.Value, error) {
	if r.store == nil {
		return expr.Value{}, errors.New("this space saves nothing")
	}
	key, name := "", path
	if who, v, ok := strings.Cut(path, "."); ok {
		key, name = ScriptKey(who), v
	}
	v, ok, err := r.store.Read(key, name)
	if err != nil {
		return expr.Value{}, err
	}
	if !ok {
		return expr.NullValue(), nil
	}
	return v, nil
}

// flushEffects drops effects and counts errors of rooms about to close.
func (r *runner) flushEffects() {
	for _, e := range r.rooms {
		if e != r.e {
			r.printEffects(e)
		}
	}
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
	for _, e := range r.rooms {
		r.printEffects(e)
	}
}

// printEffects prints an instance's effects and errors.
func (r *runner) printEffects(e *Engine) {
	for _, ef := range e.TakeEffects() {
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
	for _, msg := range e.TakeErrors() {
		fmt.Fprintf(r.w, "   error: %s\n", msg)
		if !r.allowErrors {
			r.failures++
		}
	}
	if p := e.Paused(); p != "" && !e.pauseCounted {
		e.pauseCounted = true
		r.failures++
	}
	e.TakeChanges() // keep the change set small; the test prints full state
}

// flatten lists all state of every instance, private variables included,
// as key -> JSON; instance 2 and up have "room2." and so on in front.
func (r *runner) flatten() map[string]string {
	out := map[string]string{}
	for i, e := range r.rooms {
		prefix := ""
		if i > 0 {
			prefix = fmt.Sprintf("room%d.", i+1)
		}
		for k, v := range flattenEngine(e) {
			out[prefix+k] = v
		}
	}
	return out
}

func flattenEngine(e *Engine) map[string]string {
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
		for k, end := range e.keyed[i] {
			out["timer."+n+"["+k+"]"] = "ends " + fmtMs(end)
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
	for n, pt := range e.portals {
		out["portal."+n] = js(pt)
	}
	for _, x := range e.npcOrder {
		pos, _, _, _ := x.at(e.now)
		doing := x.mode.String()
		if x.held {
			doing += ", waiting"
		} else if x.walking() {
			doing += ", walking"
		}
		line := fmt.Sprintf("%s at %s (%s)", map[bool]string{true: "shown", false: "hidden"}[x.st.Visible],
			vec(roundVec(pos)), doing)
		if x.st.Say != "" {
			line += fmt.Sprintf(" says %q", x.st.Say)
		}
		out["npc."+x.name] = line
	}
	for n, cv := range e.canvases {
		line := fmt.Sprintf("%d blocks, rev %d", cv.count, cv.rev)
		switch {
		case cv.everyone:
			line += ", everyone builds"
		case len(cv.builders) > 0:
			line += fmt.Sprintf(", %d may build", len(cv.builders))
		}
		if cv.label != "" {
			line += fmt.Sprintf(", label %q", cv.label)
		}
		if cv.ghost != "" {
			line += ", ghost " + cv.ghost
		}
		out["canvas."+n] = line
	}
	for n, items := range e.sets {
		for i, it := range items {
			if it.Model != "" || it.Label != "" {
				out[fmt.Sprintf("set.%s[%d]", n, i)] = js(it)
			}
		}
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
