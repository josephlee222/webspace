package logic

import (
	_ "time/tzdata" // today() in any time_zone, also where the OS has no zone files (Windows, small images)

	"crypto/sha256"
	"encoding/base32"
	"fmt"
	"math"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// Saved is where an engine keeps the variables rules.json names in "saved"
// (v0.3 M14): the room gives each engine its own, from the space's hub
// (package saved), which writes them to the server's store. Every call
// comes from the room goroutine and must not block on the disk for long.
type Saved interface {
	// Room returns the stored values of saved room variables, by name, with
	// renames applied and values of the wrong kind left out. Start calls it.
	Room() map[string]expr.Value
	// Player returns what the store has of the player with key. Join
	// calls it.
	Player(key, name string) SavedPlayer
	// SetRoom records a saved room variable's new value. An error (a
	// limit) refuses the change.
	SetRoom(name string, v expr.Value) error
	// SetPlayer records a player's saved variable.
	SetPlayer(key, name string, v expr.Value) error
	// Left tells the store a player left; it writes them soon.
	Left(key string)
	// Timers returns the running saved timers: name -> key ("" for an
	// unkeyed timer) -> end on the wall clock (Unix milliseconds).
	Timers() map[string]map[string]int64
	// SetTimer records a saved timer's end (0: stopped or done).
	SetTimer(name, key string, endMs int64) error
	// Leader reports whether this room fires saved timers: one room of a
	// space does, so timer.done runs once however many rooms are open.
	Leader() bool
	// Changes returns the saved room values and timers other rooms of the
	// space set since the last call (instances share them).
	Changes() []SavedChange
	// Ranking returns the top n players of the whole space (present or
	// not) by a saved number player variable.
	Ranking(name string, n int) []SavedRank
	// Canvases returns saved canvases (PackCanvas), by name. Start calls
	// it.
	Canvases() map[string][]byte
	// SetCanvas records a saved canvas (PackCanvas).
	SetCanvas(name string, packed []byte) error
	// Slot returns a stored copy of a build; SetSlot stores one and
	// DropSlot forgets it (0.4.0 M20.12).
	Slot(key string) (SavedSlot, bool)
	SetSlot(key string, s SavedSlot) error
	DropSlot(key string) error
}

// SavedPlayer is what the store has of a joining player.
type SavedPlayer struct {
	Vals  map[string]expr.Value
	Known bool  // the space has seen them before
	Seen  int64 // Unix seconds of their last visit (Known only)
}

// SavedChange is a saved room variable, timer or canvas another room
// changed.
type SavedChange struct {
	Name  string
	Value expr.Value
	// Canvas changes: the canvas's new cells (run-length).
	Canvas bool
	Cells  []byte
	// Timer changes: Key and EndMs (0: stopped).
	Timer bool
	Key   string
	EndMs int64
}

// SavedRank is one line of saved_ranking().
type SavedRank struct {
	Key   string // KeyID
	Name  string
	Value float64
}

// SavedVar describes one saved variable, for the store.
type SavedVar struct {
	Name    string
	Player  bool
	Private bool
	Init    expr.Value
}

// SavedLimits bound values read back from the store, like data files.
var SavedLimits = expr.Limits{Text: contract.MaxTextBytes, Items: MaxDataItems, Depth: 8}

// HasSaved reports whether any variable is saved.
func (p *Program) HasSaved() bool {
	for _, v := range p.vars {
		if v.saved {
			return true
		}
	}
	for _, v := range p.pvars {
		if v.saved {
			return true
		}
	}
	for _, s := range p.timerSaved {
		if s {
			return true
		}
	}
	// A space with canvases keeps its slots (copies of builds) in the store.
	return len(p.setSaved) > 0 || len(p.canvasSaved) > 0 || (p.HasRules() && len(p.Public.Canvases) > 0)
}

// SavedCanvases lists the canvases named in saved.
func (p *Program) SavedCanvases() []string { return sortedKeys(p.canvasSaved) }

// SavedSetName is the store's name for a saved prop set's items (v0.3
// M18): "@" and the set's name, which no variable can have.
func SavedSetName(set string) string { return "@" + set }

// SavedTimers lists the timers named in saved.
func (p *Program) SavedTimers() []string {
	var out []string
	for i, s := range p.timerSaved {
		if s {
			out = append(out, p.timers[i])
		}
	}
	return out
}

// SavedVars lists the saved variables: room variables first, each group by
// name.
func (p *Program) SavedVars() []SavedVar {
	var out []SavedVar
	for _, v := range p.vars {
		if v.saved {
			out = append(out, SavedVar{Name: v.name, Private: v.private, Init: v.init})
		}
	}
	for _, v := range p.pvars {
		if v.saved {
			out = append(out, SavedVar{Name: v.name, Player: true, Private: v.private, Init: v.init})
		}
	}
	for _, n := range sortedKeys(p.setSaved) {
		// The items that differ from logic.json's start: {"4": {"model": "soil", "label": "..."}}.
		out = append(out, SavedVar{Name: SavedSetName(n), Init: expr.MapValue(map[string]expr.Value{})})
	}
	return out
}

// SavedKeepDays is how long the store keeps players who stay away.
func (p *Program) SavedKeepDays() int { return p.keepDays }

// SavedRenames returns saved_renames (old name -> new name); do not change it.
func (p *Program) SavedRenames() map[string]string { return p.renames }

func (p *Program) compileSaved(r *Rules, ps *problems) {
	const file = "logic/rules.json"
	seen := map[string]bool{}
	p.setSaved = map[string]bool{}
	p.canvasSaved = map[string]bool{}
	for i, n := range r.Saved {
		label := fmt.Sprintf("%s: saved[%d]", file, i)
		if seen[n] {
			ps.addf("%s: %q is named twice", label, n)
			continue
		}
		seen[n] = true
		_, isSet := p.Public.Sets[n]
		_, isVar := p.varIndex[n]
		_, isPvar := p.pvarIndex[n]
		_, isTimer := p.timerIndex[n]
		_, isCanvas := p.Public.Canvases[n]
		if (isSet || isCanvas) && (isVar || isPvar || isTimer) {
			kind := "prop set"
			if isCanvas {
				kind = "canvas"
			}
			ps.addf("%s: %q is a %s and a variable or timer: rename one so saved says which", label, n, kind)
			continue
		}
		if j, ok := p.varIndex[n]; ok {
			p.vars[j].saved = true
		} else if j, ok := p.pvarIndex[n]; ok {
			p.pvars[j].saved = true
		} else if j, ok := p.timerIndex[n]; ok {
			p.timerSaved[j] = true
		} else if _, ok := p.Public.Sets[n]; ok {
			p.setSaved[n] = true
		} else if isCanvas {
			p.canvasSaved[n] = true
		} else {
			ps.addf("%s: %q is not a variable, player variable, timer, prop set or canvas", label, n)
		}
	}
	p.keepDays = DefaultSavedKeepDays
	if k := r.SavedKeepDays; k != nil {
		if *k < 1 || *k > contract.MaxSavedKeepDays || *k != math.Trunc(*k) {
			ps.addf("%s: saved_keep_days must be a whole number from 1 to %d", file, contract.MaxSavedKeepDays)
		} else {
			p.keepDays = int(*k)
		}
	}
	p.renames = map[string]string{}
	for _, old := range sortedKeys(r.SavedRenames) {
		to := r.SavedRenames[old]
		label := file + ": saved_renames." + old
		if !checkName(ps, label, old) {
			continue
		}
		if !seen[to] {
			ps.addf("%s: %q is not in saved", label, to)
			continue
		}
		if seen[old] {
			ps.addf("%s: %q is still saved under that name", label, old)
			continue
		}
		p.renames[old] = to
	}
	if len(r.Saved) > 0 {
		size := 0
		for _, v := range p.pvars {
			if v.saved {
				size += len(v.name) + v.init.Size()
			}
		}
		if size > MaxSavedPlayerBytes {
			ps.addf("%s: saved player variables start at %d bytes, more than %d", file, size, MaxSavedPlayerBytes)
		}
	}
}

// loadSavedRoom puts stored room values in place of the starting ones,
// before room.start runs.
func (e *Engine) loadSavedRoom() {
	if e.opts.Saved == nil {
		return
	}
	stored := e.opts.Saved.Canvases()
	for _, n := range sortedKeys(stored) {
		e.loadCanvasCells(n, stored[n])
	}
	for name, v := range e.opts.Saved.Room() {
		if set, ok := strings.CutPrefix(name, "@"); ok {
			e.loadSetItems(set, v)
			continue
		}
		i, ok := e.p.varIndex[name]
		if !ok || !e.p.vars[i].saved || v.Kind() != e.vars[i].Kind() {
			continue
		}
		e.varBytes += v.Size() - e.vars[i].Size()
		e.vars[i] = v
		if !e.p.vars[i].private {
			e.d.vars[i] = true
		}
	}
}

// loadSavedTimers restarts the saved timers that were running: the time
// the server was away counts, so one that ran out meanwhile fires on the
// first tick.
func (e *Engine) loadSavedTimers() {
	if e.opts.Saved == nil {
		return
	}
	nowMs := e.opts.Wall().UnixMilli()
	timers := e.opts.Saved.Timers()
	for _, name := range sortedKeys(timers) {
		i, ok := e.p.timerIndex[name]
		if !ok || !e.p.timerSaved[i] {
			continue
		}
		for _, k := range sortedKeys(timers[name]) {
			e.setTimerEnd(i, k, e.now+time.Duration(max(timers[name][k]-nowMs, 0))*time.Millisecond)
		}
	}
}

// setTimerEnd starts (or moves) timer i's instance key; false when the room
// has MaxKeyedTimers keyed timers already.
func (e *Engine) setTimerEnd(i int, key string, end time.Duration) bool {
	if key == "" {
		e.timers[i] = timer{running: true, end: end}
		e.d.timers[i] = true
		return true
	}
	if e.keyed[i] == nil {
		e.keyed[i] = map[string]time.Duration{}
	}
	if _, has := e.keyed[i][key]; !has {
		if e.nKeyed >= MaxKeyedTimers {
			return false
		}
		e.nKeyed++
	}
	e.keyed[i][key] = end
	return true
}

// stopTimer stops timer i's instance key; false if it was not running.
func (e *Engine) stopTimer(i int, key string) bool {
	if key == "" {
		if !e.timers[i].running {
			return false
		}
		e.timers[i].running = false
		e.d.timers[i] = true
		return true
	}
	if _, has := e.keyed[i][key]; !has {
		return false
	}
	delete(e.keyed[i], key)
	e.nKeyed--
	return true
}

// wallMs is the wall-clock time (Unix ms) of room time t.
func (e *Engine) wallMs(t time.Duration) int64 {
	return e.opts.Wall().UnixMilli() + (t - e.now).Milliseconds()
}

// pullSaved applies saved room values other rooms of the space set: each
// fires var.changed here too, as if a rule of this room had set it.
func (e *Engine) pullSaved() {
	if e.opts.Saved == nil {
		return
	}
	changes := e.opts.Saved.Changes()
	nowMs := e.opts.Wall().UnixMilli()
	for _, c := range changes {
		if c.Canvas {
			e.loadCanvasCells(c.Name, c.Cells)
			continue
		}
		if c.Timer {
			if i, ok := e.p.timerIndex[c.Name]; ok && e.p.timerSaved[i] {
				if c.EndMs == 0 {
					e.stopTimer(i, c.Key)
				} else {
					e.setTimerEnd(i, c.Key, e.now+time.Duration(max(c.EndMs-nowMs, 0))*time.Millisecond)
				}
			}
			continue
		}
		if set, ok := strings.CutPrefix(c.Name, "@"); ok {
			e.loadSetItems(set, c.Value)
			continue
		}
		i, ok := e.p.varIndex[c.Name]
		if !ok || !e.p.vars[i].saved {
			continue
		}
		old := e.vars[i]
		if c.Value.Kind() != old.Kind() || expr.Equal(old, c.Value) {
			continue
		}
		if e.varBytes+c.Value.Size()-old.Size() > MaxVarBytes {
			e.errorf("saved %q from another room: variables would use more than %d bytes", c.Name, MaxVarBytes)
			continue
		}
		e.varBytes += c.Value.Size() - old.Size()
		e.vars[i] = c.Value
		if !e.p.vars[i].private {
			e.d.vars[i] = true
		}
		e.queue = append(e.queue, event{kind: "var.changed", varName: c.Name, value: c.Value, old: old, depth: 1})
	}
	if len(changes) > 0 {
		e.drain()
	}
}

// KeyID is a player's id in saved data (and, from M14-B, player.key): the
// first 12 base32 characters of the SHA-256 of their key, stable on one
// server and short enough to show.
func KeyID(key string) string {
	sum := sha256.Sum256([]byte(key))
	return strings.ToLower(base32.StdEncoding.EncodeToString(sum[:])[:12])
}
