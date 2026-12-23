package logic

import (
	"errors"
	"fmt"
	"math"
	"math/rand/v2"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// Input errors: the room counts them as strikes, like refused chat.
var (
	ErrUnknownPlayer = errors.New("logic: unknown player")
	ErrUnknownTarget = errors.New("logic: no such interactable or pane")
	ErrTooFar        = errors.New("logic: too far away")
	ErrBadInput      = errors.New("logic: malformed input")
	ErrPaused        = errors.New("logic: paused")
)

// Input limits.
const (
	// InteractSlack is how far past an interactable's range a press still
	// counts (positions arrive up to a snapshot late).
	InteractSlack = 0.75
	maxErrors     = 50
	maxEventLog   = 50
	// Toasts and chat lines a room may send to everyone, and toasts to one
	// player (each player has their own budget, so a busy room never drops
	// someone's own feedback): rate per second and burst.
	noticeRate, noticeBurst       = 4.0, 8.0
	ownNoticeRate, ownNoticeBurst = 2.0, 4.0
)

// Options tune an Engine.
type Options struct {
	// Seed makes random() and pick() repeatable (tests, wsd logic test).
	// 0 picks a random seed.
	Seed uint64
	// Log, when set, gets errors and the reason logic paused.
	Log func(msg string)
	// Saved, when set, keeps the variables rules.json names in "saved".
	// Without it they behave like the rest.
	Saved Saved
	// Wall is the wall clock for now(), today() and saved timers;
	// default time.Now.
	Wall func() time.Time
	// Role gives a player's role by their key: "owner", "moderator" or ""
	// (player.role). It is asked each time a rule reads it, so a role granted
	// on the admin page counts at once. Nil: nobody has a role.
	Role func(key string) string
}

// Engine runs one Program for one room. It is not safe for concurrent use:
// the room goroutine owns it.
type Engine struct {
	p    *Program
	opts Options
	rng  *rand.Rand
	now  time.Duration

	vars     []expr.Value
	varBytes int
	players  []*player
	byID     map[uint32]*player
	kept     map[string]*keptVars
	states   []string                   // by machine index
	timers   []timer                    // by timer index
	keyed    []map[string]time.Duration // keyed timers' ends, by timer index
	nKeyed   int
	things   map[string]*ThingState
	lights   map[string]*LightState
	panes    map[string]*PaneState
	portals  map[string]*PortalState
	npcs     map[string]*npc
	npcOrder []*npc // by name
	sets     map[string][]SetItem
	npcNext  time.Duration
	// Build canvases: their state, this tick's canvas.changed and the
	// edits to send; slots live here when there is no store.
	canvases  map[string]*canvasState
	canvasEvs []*canvasEvent
	batches   []CanvasBatch
	memSlots  map[string]SavedSlot

	queue        []event
	draining     bool
	budget       int
	paused       string
	pauseCounted bool // wsd logic test counted the pause as a failure
	started      bool

	d       dirty
	effects []Effect
	errs    []string
	log     []loggedEvent // the last events, a ring: put into words only when someone reads them
	logNext int           // where the next event goes once the ring is full
	notices bucket        // toasts and chat lines to everyone
}

type player struct {
	id       uint32
	key      string
	keyID    string // KeyID(key): player.key
	name     string
	vars     []expr.Value
	pos      [3]float64
	hasPos   bool
	moved    bool
	zones    uint64
	touching []touched // set items within reach that already fired touch
	personal map[string]*PaneState
	notices  bucket // toasts to this player alone
}

// bucket is a token bucket on the room's clock: rate tokens a second up to
// burst, full when new.
type bucket struct {
	used float64 // tokens taken and not yet refilled
	t    time.Duration
}

func (b *bucket) take(now time.Duration, rate, burst float64) bool {
	b.used = math.Max(0, b.used-(now-b.t).Seconds()*rate)
	b.t = now
	if b.used+1 > burst {
		return false
	}
	b.used++
	return true
}

type keptVars struct {
	vars  []expr.Value
	until time.Duration
}

type timer struct {
	running bool
	end     time.Duration
}

// event is something rules can react to.
type event struct {
	kind    string
	who     uint32
	name    string // emit
	target  string
	zone    string
	pane    string
	button  string
	timer   string
	machine string
	state   string
	from    string
	varName string
	npc     string // npc.arrived, npc.near, npc.far
	canvas  string // canvas.changed, with placed, erased and count
	placed  int
	erased  int
	count   int
	item    int     // interact with a set's item: its index + 1 (0 for none)
	key     string  // timer.done of a keyed timer
	first   bool    // player.join: never seen in this space before
	away    float64 // player.join: seconds since the last visit
	value   expr.Value
	old     expr.Value
	depth   int
}

func (ev *event) filter(field string) string {
	switch field {
	case "target":
		return ev.target
	case "zone":
		return ev.zone
	case "pane":
		return ev.pane
	case "button":
		return ev.button
	case "timer":
		return ev.timer
	case "machine":
		return ev.machine
	case "state":
		return ev.state
	case "var":
		return ev.varName
	case "name":
		return ev.name
	case "npc":
		return ev.npc
	case "canvas":
		return ev.canvas
	}
	return ""
}

// loggedEvent is an event and when it happened, for the admin page.
type loggedEvent struct {
	at time.Duration
	ev *event
}

func (ev *event) describe() string {
	var b strings.Builder
	b.WriteString(ev.kind)
	for _, kv := range [][2]string{{"name", ev.name}, {"target", ev.target}, {"zone", ev.zone}, {"pane", ev.pane},
		{"button", ev.button}, {"timer", ev.timer}, {"machine", ev.machine}, {"state", ev.state}, {"var", ev.varName}, {"npc", ev.npc}, {"canvas", ev.canvas}} {
		if kv[1] != "" {
			fmt.Fprintf(&b, " %s=%s", kv[0], kv[1])
		}
	}
	if ev.who != 0 {
		fmt.Fprintf(&b, " who=%d", ev.who)
	}
	if !ev.value.IsNull() {
		b.WriteString(" value=")
		j, _ := ev.value.MarshalJSON()
		b.Write(j)
	}
	return b.String()
}

// NewEngine makes an engine for one room. Call Start once, then Tick every
// room tick.
func NewEngine(p *Program, opts Options) *Engine {
	seed := opts.Seed
	if seed == 0 {
		seed = rand.Uint64()
	}
	if opts.Wall == nil {
		opts.Wall = time.Now
	}
	if !p.HasSaved() {
		opts.Saved = nil
	}
	e := &Engine{
		p: p, opts: opts, rng: rand.New(rand.NewPCG(seed, seed^0x9e3779b97f4a7c15)),
		byID: map[uint32]*player{}, kept: map[string]*keptVars{},
		things: map[string]*ThingState{}, lights: map[string]*LightState{}, panes: map[string]*PaneState{},
		portals: map[string]*PortalState{}, sets: map[string][]SetItem{}, d: newDirty(), budget: MaxActionsATick,
		memSlots: map[string]SavedSlot{},
	}
	for _, v := range p.vars {
		e.vars = append(e.vars, v.init)
		e.varBytes += len(v.name) + v.init.Size()
	}
	for _, m := range p.machines {
		e.states = append(e.states, m.initial)
	}
	e.timers = make([]timer, len(p.timers))
	e.keyed = make([]map[string]time.Duration, len(p.timers))
	for n, t := range p.Public.Things {
		vis := t.Visible == nil || *t.Visible
		e.things[n] = &ThingState{Visible: vis}
	}
	for n, l := range p.Public.Lights {
		on := l.On == nil || *l.On
		e.lights[n] = &LightState{On: on, Color: l.Color, Energy: l.Energy}
	}
	for n, pn := range p.Public.Panes {
		e.panes[n] = &PaneState{Visible: pn.Visible}
	}
	for n, pt := range p.Public.Portals {
		e.portals[n] = &PortalState{Active: pt.Active == nil || *pt.Active}
	}
	e.initNpcs()
	e.initSets()
	e.initCanvases()
	return e
}

// MinApp is logic.json's min_app ("" for none).
func (e *Engine) MinApp() string { return e.p.Public.MinApp }

// Now is the engine's room clock.
func (e *Engine) Now() time.Duration { return e.now }

// Paused returns why logic stopped, or "".
func (e *Engine) Paused() string { return e.paused }

// Start runs every machine's initial on_enter actions and room.start.
func (e *Engine) Start(now time.Duration) {
	if e.started {
		return
	}
	e.started = true
	e.now = now
	if !e.p.HasRules() {
		return
	}
	e.loadSavedRoom()
	e.loadSavedTimers()
	for i, m := range e.p.machines {
		s := &scope{e: e, ev: &event{kind: "room.start"}}
		if !s.run(m.states[e.states[i]].enter) {
			break
		}
		e.queue = append(e.queue, event{kind: "state.enter", machine: m.name, state: e.states[i], depth: 1})
	}
	e.fire(event{kind: "room.start"})
}

// allowance is how many actions the room may run in a tick.
func (e *Engine) allowance() int { return MaxActionsATick + MaxActionsEach*len(e.byID) }

// Tick advances the room clock to now: it finds zone entries and exits,
// fires due timers, forgets players who left long enough ago, and resets
// the per-tick action budget.
func (e *Engine) Tick(now time.Duration) {
	if now > e.now {
		e.now = now
	}
	e.budget = e.allowance()
	e.fireCanvasEvents()
	if e.paused != "" || !e.p.HasRules() {
		return
	}
	e.pullSaved()
	for key, k := range e.kept {
		if e.now >= k.until {
			e.varBytes -= varsSize(e.p.pvars, k.vars)
			delete(e.kept, key)
		}
	}
	if len(e.p.zones) > 0 || len(e.p.touch) > 0 {
		for _, pl := range append([]*player(nil), e.players...) {
			if pl.moved {
				pl.moved = false
				e.updateZones(pl)
				e.updateTouch(pl)
			}
		}
	}
	e.updateNpcs()
	for e.paused == "" {
		i, key, ok := e.dueTimer()
		if !ok {
			break
		}
		if key == "" {
			e.timers[i].running = false
			e.d.timers[i] = true
		} else {
			delete(e.keyed[i], key)
			e.nKeyed--
		}
		if e.p.timerSaved[i] && e.opts.Saved != nil {
			if err := e.opts.Saved.SetTimer(e.p.timers[i], key, 0); err != nil {
				e.errorf("timer %s: %v", e.p.timers[i], err)
			}
		}
		e.fire(event{kind: "timer.done", timer: e.p.timers[i], key: key})
	}
}

// dueTimer finds the timer that ended first (ties: declared first, then
// by key; an unkeyed timer before keyed ones).
func (e *Engine) dueTimer() (int, string, bool) {
	bi, bk, found := -1, "", false
	var bend time.Duration
	better := func(end time.Duration, i int, k string) bool {
		if !found || end != bend {
			return !found || end < bend
		}
		return i < bi || (i == bi && k < bk)
	}
	for i, t := range e.timers {
		if t.running && t.end <= e.now && e.mayFire(i) && better(t.end, i, "") {
			bi, bk, bend, found = i, "", t.end, true
		}
	}
	for i, m := range e.keyed {
		if len(m) == 0 || !e.mayFire(i) {
			continue
		}
		for k, end := range m {
			if end <= e.now && better(end, i, k) {
				bi, bk, bend, found = i, k, end, true
			}
		}
	}
	return bi, bk, found
}

// mayFire: a saved timer runs out in one room of the space only.
func (e *Engine) mayFire(i int) bool {
	return !e.p.timerSaved[i] || e.opts.Saved == nil || e.opts.Saved.Leader()
}

func (e *Engine) updateZones(pl *player) {
	var in uint64
	for i, z := range e.p.zones {
		if pl.hasPos && z.holds(pl.pos) {
			in |= 1 << i
		}
	}
	e.zoneChange(pl, in)
}

func (e *Engine) zoneChange(pl *player, in uint64) {
	left, entered := pl.zones&^in, in&^pl.zones
	pl.zones = in
	for i, z := range e.p.zones {
		if left&(1<<i) != 0 {
			e.queue = append(e.queue, event{kind: "zone.exit", zone: z.name, who: pl.id})
		}
	}
	for i, z := range e.p.zones {
		if entered&(1<<i) != 0 {
			e.queue = append(e.queue, event{kind: "zone.enter", zone: z.name, who: pl.id})
		}
	}
	e.drain()
}

func inBox(p, lo, hi [3]float64) bool {
	for k := 0; k < 3; k++ {
		if p[k] < lo[k] || p[k] > hi[k] {
			return false
		}
	}
	return true
}

// Join adds a player. A player who left less than keep_players_seconds ago
// with the same key gets their variables back.
// role is pl's role: "owner", "moderator" or "" (Options.Role).
// role is player.role: "owner", "moderator" or "none" (never empty, so
// `player.role != 'none'` as the docs write it means a role).
func (e *Engine) role(pl *player) string {
	if e.opts.Role == nil || pl.key == "" {
		return "none"
	}
	if r := e.opts.Role(pl.key); r != "" {
		return r
	}
	return "none"
}

func (e *Engine) Join(id uint32, key, name string) {
	if _, ok := e.byID[id]; ok || id == 0 {
		return
	}
	pl := &player{id: id, key: key, name: name, personal: map[string]*PaneState{}}
	if key != "" {
		pl.keyID = KeyID(key)
	}
	first, away := true, 0.0
	var sp SavedPlayer
	if e.opts.Saved != nil && key != "" {
		sp = e.opts.Saved.Player(key, name)
		if sp.Known {
			first, away = false, math.Max(0, float64(e.opts.Wall().Unix()-sp.Seen))
		}
	}
	if k := e.kept[key]; k != nil && key != "" {
		pl.vars = k.vars
		delete(e.kept, key)
		first, away = false, math.Max(0, (e.p.keep-(k.until-e.now)).Seconds())
	} else {
		for _, v := range e.p.pvars {
			pl.vars = append(pl.vars, v.init)
		}
		for name, v := range sp.Vals {
			i, ok := e.p.pvarIndex[name]
			if ok && e.p.pvars[i].saved && v.Kind() == pl.vars[i].Kind() {
				pl.vars[i] = v
			}
		}
		e.varBytes += varsSize(e.p.pvars, pl.vars)
	}
	e.players = append(e.players, pl)
	e.byID[id] = pl
	for i, v := range e.p.pvars {
		if !v.private {
			e.d.player(id, i)
		}
	}
	if e.varBytes > MaxVarBytes {
		e.pause(fmt.Sprintf("variables use more than %d bytes", MaxVarBytes))
		return
	}
	e.fire(event{kind: "player.join", who: id, first: first, away: math.Round(away)})
}

// Leave removes a player: zone exits and player.leave run first, so rules
// can still read the player's variables.
func (e *Engine) Leave(id uint32) {
	pl := e.byID[id]
	if pl == nil {
		return
	}
	if pl.zones != 0 && e.p.HasRules() && e.paused == "" {
		e.zoneChange(pl, 0)
	}
	e.fire(event{kind: "player.leave", who: id})
	e.forgetPlayer(id)
	delete(e.byID, id)
	for i, q := range e.players {
		if q == pl {
			e.players = append(e.players[:i], e.players[i+1:]...)
			break
		}
	}
	if e.p.keep > 0 && pl.key != "" && e.p.HasRules() {
		if old := e.kept[pl.key]; old != nil {
			e.varBytes -= varsSize(e.p.pvars, old.vars)
		}
		e.kept[pl.key] = &keptVars{vars: pl.vars, until: e.now + e.p.keep}
	} else {
		e.varBytes -= varsSize(e.p.pvars, pl.vars)
	}
	delete(e.d.players, id)
	delete(e.d.personal, id)
	e.d.gone = append(e.d.gone, id)
	if e.opts.Saved != nil && pl.key != "" {
		e.opts.Saved.Left(pl.key)
	}
}

// Move records a player's position (metres); zones update on the next Tick.
func (e *Engine) Move(id uint32, pos [3]float64) {
	pl := e.byID[id]
	if pl == nil {
		return
	}
	if !pl.hasPos || pl.pos != pos {
		pl.pos, pl.hasPos, pl.moved = pos, true, true
	}
}

// Interact is a player pressing an interactable, an NPC, or item `index`
// of a prop set (-1 for the others).
func (e *Engine) Interact(id uint32, target string, index int) error {
	pl := e.byID[id]
	if pl == nil {
		return ErrUnknownPlayer
	}
	at, r, ok := e.interactable(target)
	if _, set := e.sets[target]; set {
		at, r, ok = e.setItem(target, index)
	} else if index >= 0 {
		ok = false
	}
	if !ok {
		return ErrUnknownTarget
	}
	if r == 0 {
		r = contract.DefaultInteractRange
	}
	if !pl.hasPos || dist(pl.pos, at) > r+InteractSlack {
		return ErrTooFar
	}
	if e.paused != "" {
		return ErrPaused
	}
	item := 0
	if _, set := e.sets[target]; set {
		item = index + 1
	}
	e.fire(event{kind: "interact", target: target, who: id, item: item})
	return nil
}

// interactable finds an interact target: an interactable, or a visible
// NPC with a prompt (where it is now).
func (e *Engine) interactable(target string) ([3]float64, float64, bool) {
	if it, ok := e.p.Public.Interactables[target]; ok {
		return it.At, it.Range, true
	}
	if x := e.npcs[target]; x != nil && x.def.Prompt != "" && x.st.Visible {
		pos, _ := e.npcPos(target)
		return pos, x.def.Range, true
	}
	return [3]float64{}, 0, false
}

// PaneButton is a player pressing a button on a pane they can see. value is
// what the button sends (a choice, say), at most contract.MaxPaneValue.
func (e *Engine) PaneButton(id uint32, pane, button, value string) error {
	pl := e.byID[id]
	if pl == nil {
		return ErrUnknownPlayer
	}
	if !nameRE.MatchString(button) || len(value) > contract.MaxPaneValue {
		return ErrBadInput
	}
	pub, ok := e.panes[pane]
	if !ok {
		return ErrUnknownTarget
	}
	if mine := pl.personal[pane]; !pub.Visible && (mine == nil || !mine.Visible) {
		return ErrUnknownTarget
	}
	if e.paused != "" {
		return ErrPaused
	}
	e.fire(event{kind: "pane.button", pane: pane, button: button, value: expr.TextValue(value), who: id})
	return nil
}

func dist(a, b [3]float64) float64 {
	dx, dy, dz := a[0]-b[0], a[1]-b[1], a[2]-b[2]
	return math.Sqrt(dx*dx + dy*dy + dz*dz)
}

func (e *Engine) fire(ev event) {
	e.queue = append(e.queue, ev)
	e.drain()
}

func (e *Engine) drain() {
	if e.draining {
		return
	}
	e.draining = true
	defer func() { e.draining = false }()
	for len(e.queue) > 0 && e.paused == "" && e.p.HasRules() {
		ev := e.queue[0]
		e.queue = e.queue[1:]
		if ev.depth > MaxEmitDepth {
			e.pause(fmt.Sprintf("events caused events more than %d deep (%s)", MaxEmitDepth, ev.describe()))
			break
		}
		e.dispatch(&ev)
	}
	e.queue = e.queue[:0]
}

func (e *Engine) dispatch(ev *event) {
	if len(e.log) < maxEventLog {
		e.log = append(e.log, loggedEvent{e.now, ev})
	} else {
		e.log[e.logNext] = loggedEvent{e.now, ev}
		e.logNext = (e.logNext + 1) % maxEventLog
	}
	for _, r := range e.p.byEvent[ev.kind] {
		match := true
		for f, want := range r.filters {
			if ev.filter(f) != want {
				match = false
				break
			}
		}
		if !match {
			continue
		}
		s := &scope{e: e, ev: ev, player: e.byID[ev.who]}
		if r.cond != nil {
			ok, err := r.cond.EvalBool(s)
			if err != nil {
				e.errorf("%s.if: %v", r.loc, err)
				continue
			}
			if !ok {
				continue
			}
		}
		s.run(r.do)
		if e.paused != "" {
			return
		}
	}
}

func (e *Engine) pause(reason string) {
	if e.paused != "" {
		return
	}
	e.paused = reason
	e.queue = e.queue[:0]
	if e.opts.Log != nil {
		e.opts.Log("logic paused: " + reason)
	}
}

func (e *Engine) errorf(format string, args ...any) {
	msg := fmt.Sprintf(format, args...)
	e.errs = append(e.errs, msg)
	if len(e.errs) > maxErrors {
		e.errs = e.errs[len(e.errs)-maxErrors:]
	}
	if e.opts.Log != nil {
		e.opts.Log("logic error: " + msg)
	}
}

// TakeErrors returns the errors since the last call (at most 50).
func (e *Engine) TakeErrors() []string {
	out := e.errs
	e.errs = nil
	return out
}

// EventLog returns the last 50 events, oldest first.
func (e *Engine) EventLog() []string {
	var out []string
	for i := range e.log {
		l := e.log[(e.logNext+i)%len(e.log)]
		out = append(out, fmtMs(l.at)+" "+l.ev.describe())
	}
	return out
}

// TakeEffects returns the effects since the last call.
func (e *Engine) TakeEffects() []Effect {
	out := e.effects
	e.effects = nil
	return out
}

func fmtMs(d time.Duration) string {
	return fmt.Sprintf("%.2fs", d.Seconds())
}

func ms(d time.Duration) int64 { return d.Milliseconds() }

func varsSize(defs []varDef, vals []expr.Value) int {
	n := 0
	for i, v := range vals {
		n += len(defs[i].name) + v.Size()
	}
	return n
}

// ---- state out ----

// TakeChanges returns what changed since the last call, or nil.
func (e *Engine) TakeChanges() *Changes {
	d := e.d
	e.d = newDirty()
	c := &Changes{}
	for i := range d.vars {
		if c.Vars == nil {
			c.Vars = map[string]expr.Value{}
		}
		c.Vars[e.p.vars[i].name] = e.vars[i]
	}
	for id, idx := range d.players {
		pl := e.byID[id]
		if pl == nil {
			continue
		}
		m := map[string]expr.Value{}
		for i := range idx {
			m[e.p.pvars[i].name] = pl.vars[i]
		}
		if c.Players == nil {
			c.Players = map[uint32]map[string]expr.Value{}
		}
		c.Players[id] = m
	}
	c.Gone = d.gone
	for i := range d.states {
		if c.States == nil {
			c.States = map[string]string{}
		}
		c.States[e.p.machines[i].name] = e.states[i]
	}
	for i := range d.timers {
		if c.Timers == nil {
			c.Timers = map[string]TimerState{}
		}
		c.Timers[e.p.timers[i]] = e.timerState(i)
	}
	for n := range d.things {
		if c.Things == nil {
			c.Things = map[string]ThingState{}
		}
		c.Things[n] = *e.things[n]
	}
	for n := range d.lights {
		if c.Lights == nil {
			c.Lights = map[string]LightState{}
		}
		c.Lights[n] = *e.lights[n]
	}
	for n := range d.panes {
		if c.Panes == nil {
			c.Panes = map[string]PaneState{}
		}
		c.Panes[n] = clonePane(e.panes[n])
	}
	for n := range d.portals {
		if c.Portals == nil {
			c.Portals = map[string]PortalState{}
		}
		c.Portals[n] = *e.portals[n]
	}
	for n := range d.npcs {
		if c.Npcs == nil {
			c.Npcs = map[string]NpcState{}
		}
		c.Npcs[n] = e.npcs[n].st
	}
	for n, idx := range d.sets {
		if c.Sets == nil {
			c.Sets = map[string]map[int]SetItem{}
		}
		m := map[int]SetItem{}
		for i := range idx {
			m[i] = e.sets[n][i]
		}
		c.Sets[n] = m
	}
	for n := range d.canvases {
		if c.Canvases == nil {
			c.Canvases = map[string]CanvasState{}
		}
		c.Canvases[n] = e.canvases[n].state(d.canvasCells[n])
	}
	for id, names := range d.personal {
		pl := e.byID[id]
		if pl == nil {
			continue
		}
		m := map[string]PaneState{}
		for n := range names {
			if ps := pl.personal[n]; ps != nil {
				m[n] = clonePane(ps)
			} else {
				m[n] = PaneState{}
			}
		}
		if c.Personal == nil {
			c.Personal = map[uint32]map[string]PaneState{}
		}
		c.Personal[id] = m
	}
	if c.Empty() {
		return nil
	}
	return c
}

// Full returns the whole public state, plus the personal panes of player
// forID (0 for none): what a joining app needs.
func (e *Engine) Full(forID uint32) *Changes {
	c := &Changes{Vars: map[string]expr.Value{}, Players: map[uint32]map[string]expr.Value{},
		States: map[string]string{}, Timers: map[string]TimerState{}, Things: map[string]ThingState{},
		Lights: map[string]LightState{}, Panes: map[string]PaneState{}, Portals: map[string]PortalState{},
		Npcs: map[string]NpcState{}}
	for i, v := range e.p.vars {
		if !v.private {
			c.Vars[v.name] = e.vars[i]
		}
	}
	for _, pl := range e.players {
		m := map[string]expr.Value{}
		for i, v := range e.p.pvars {
			if !v.private {
				m[v.name] = pl.vars[i]
			}
		}
		c.Players[pl.id] = m
	}
	for i, m := range e.p.machines {
		c.States[m.name] = e.states[i]
	}
	for i, n := range e.p.timers {
		c.Timers[n] = e.timerState(i)
	}
	for n, t := range e.things {
		c.Things[n] = *t
	}
	for n, l := range e.lights {
		c.Lights[n] = *l
	}
	for n, ps := range e.panes {
		c.Panes[n] = clonePane(ps)
	}
	for n, pt := range e.portals {
		c.Portals[n] = *pt
	}
	for n, x := range e.npcs {
		c.Npcs[n] = x.st
	}
	for n, items := range e.sets {
		if c.Sets == nil {
			c.Sets = map[string]map[int]SetItem{}
		}
		m := make(map[int]SetItem, len(items))
		for i, it := range items {
			m[i] = it
		}
		c.Sets[n] = m
	}
	for n, cv := range e.canvases {
		if c.Canvases == nil {
			c.Canvases = map[string]CanvasState{}
		}
		c.Canvases[n] = cv.state(true)
	}
	if pl := e.byID[forID]; pl != nil && len(pl.personal) > 0 {
		m := map[string]PaneState{}
		for n, ps := range pl.personal {
			m[n] = clonePane(ps)
		}
		c.Personal = map[uint32]map[string]PaneState{forID: m}
	}
	return c
}

func (e *Engine) timerState(i int) TimerState {
	t := e.timers[i]
	if !t.running {
		return TimerState{}
	}
	return TimerState{Running: true, EndMs: ms(t.end)}
}

func clonePane(p *PaneState) PaneState {
	out := PaneState{Visible: p.Visible}
	if len(p.Data) > 0 {
		out.Data = make(map[string]expr.Value, len(p.Data))
		for k, v := range p.Data {
			out.Data[k] = v
		}
	}
	return out
}

// Debug returns every variable, private ones included, for author tools
// (wsd logic test, the debug page on a local server). Never send it to apps
// in a public room.
func (e *Engine) Debug() map[string]any {
	vars := map[string]expr.Value{}
	for i, v := range e.p.vars {
		vars[v.name] = e.vars[i]
	}
	players := map[string]map[string]expr.Value{}
	for _, pl := range e.players {
		m := map[string]expr.Value{}
		for i, v := range e.p.pvars {
			m[v.name] = pl.vars[i]
		}
		players[pl.name] = m
	}
	states := map[string]string{}
	for i, m := range e.p.machines {
		states[m.name] = e.states[i]
	}
	timers := map[string]float64{}
	left := func(end time.Duration) float64 { return math.Round((end-e.now).Seconds()*1000) / 1000 }
	for i, n := range e.p.timers {
		if e.timers[i].running {
			timers[n] = left(e.timers[i].end)
		}
		for k, end := range e.keyed[i] {
			timers[n+"["+k+"]"] = left(end)
		}
	}
	out := map[string]any{"vars": vars, "players": players, "states": states, "timers": timers}
	if len(e.npcOrder) > 0 {
		npcs := map[string]any{}
		for _, x := range e.npcOrder {
			pos, _, _, _ := x.at(e.now)
			npcs[x.name] = map[string]any{"at": roundVec(pos), "doing": x.mode.String(), "walking": x.walking(),
				"held": x.held, "visible": x.st.Visible}
		}
		out["npcs"] = npcs
	}
	if e.p.HasSaved() {
		// Which of these outlive the room, so the debug menu can mark them.
		sv := map[string][]string{"vars": {}, "player_vars": {}, "timers": e.p.SavedTimers()}
		for _, v := range e.p.SavedVars() {
			if v.Player {
				sv["player_vars"] = append(sv["player_vars"], v.Name)
			} else {
				sv["vars"] = append(sv["vars"], v.Name)
			}
		}
		if sv["timers"] == nil {
			sv["timers"] = []string{}
		}
		out["saved"] = sv
	}
	return out
}

// playerIDs returns the current players' ids in join order.
func (e *Engine) playerIDs() []uint32 {
	ids := make([]uint32, len(e.players))
	for i, p := range e.players {
		ids[i] = p.id
	}
	return ids
}
