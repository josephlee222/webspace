package logic

import (
	"crypto/sha256"
	"encoding/base32"
	"fmt"
	"math"
	"strings"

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
	// Player returns the stored values of the player with key, and whether
	// the space has seen that player before. Join calls it.
	Player(key, name string) (vals map[string]expr.Value, known bool)
	// SetRoom records a saved room variable's new value. An error (a
	// limit) refuses the change.
	SetRoom(name string, v expr.Value) error
	// SetPlayer records a player's saved variable.
	SetPlayer(key, name string, v expr.Value) error
	// Left tells the store a player left; it writes them soon.
	Left(key string)
	// Changes returns the saved room values other rooms of the space set
	// since the last call (instances share saved room variables).
	Changes() []SavedChange
}

// SavedChange is a saved room variable another room changed.
type SavedChange struct {
	Name  string
	Value expr.Value
}

// SavedVar describes one saved variable, for the store.
type SavedVar struct {
	Name    string
	Player  bool
	Private bool
	Init    expr.Value
}

// SavedLimits bound values read back from the store, like data files.
var SavedLimits = expr.Limits{Text: MaxTextBytes, Items: MaxDataItems, Depth: 8}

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
	return false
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
	return out
}

// SavedKeepDays is how long the store keeps players who stay away.
func (p *Program) SavedKeepDays() int { return p.keepDays }

// SavedRenames returns saved_renames (old name -> new name); do not change it.
func (p *Program) SavedRenames() map[string]string { return p.renames }

func (p *Program) compileSaved(r *Rules, ps *problems) {
	const file = "logic/rules.json"
	seen := map[string]bool{}
	for i, n := range r.Saved {
		label := fmt.Sprintf("%s: saved[%d]", file, i)
		if seen[n] {
			ps.addf("%s: %q is named twice", label, n)
			continue
		}
		seen[n] = true
		if j, ok := p.varIndex[n]; ok {
			p.vars[j].saved = true
		} else if j, ok := p.pvarIndex[n]; ok {
			p.pvars[j].saved = true
		} else {
			ps.addf("%s: %q is not a variable or player variable", label, n)
		}
	}
	p.keepDays = DefaultSavedKeepDays
	if k := r.SavedKeepDays; k != nil {
		if *k < 1 || *k > MaxSavedKeepDays || *k != math.Trunc(*k) {
			ps.addf("%s: saved_keep_days must be a whole number from 1 to %d", file, MaxSavedKeepDays)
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
	for name, v := range e.opts.Saved.Room() {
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

// loadSavedPlayer puts a joining player's stored values in place of the
// starting ones.
func (e *Engine) loadSavedPlayer(pl *player) {
	if e.opts.Saved == nil || pl.key == "" {
		return
	}
	vals, _ := e.opts.Saved.Player(pl.key, pl.name)
	for name, v := range vals {
		i, ok := e.p.pvarIndex[name]
		if ok && e.p.pvars[i].saved && v.Kind() == pl.vars[i].Kind() {
			pl.vars[i] = v
		}
	}
}

// pullSaved applies saved room values other rooms of the space set: each
// fires var.changed here too, as if a rule of this room had set it.
func (e *Engine) pullSaved() {
	if e.opts.Saved == nil {
		return
	}
	changes := e.opts.Saved.Changes()
	for _, c := range changes {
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
