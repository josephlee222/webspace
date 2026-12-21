package saved

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"sync"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
	"github.com/josephlee222/webspace/server/internal/store"
)

// Hub is one space's saved data while some room of the space is open.
type Hub struct {
	reg  *Registry
	st   store.Store
	path string
	refs int // guarded by reg.mu

	mu           sync.Mutex
	seq          uint64
	room         map[string]*roomVal
	roomBytes    int
	players      map[string]*playerRec // players some room has, or not yet written
	dirtyRoom    map[string]bool
	dirtyPlayers map[string]bool
	renamedRoom  map[string]int // old names to delete, with their bytes in the store
	timers       map[string]map[string]*timerVal
	dirtyTimers  map[string]bool
	timerBytes   map[string]int // bytes in the store, by timer name
	nTimers      int            // running saved timers
	links        []*Link        // open rooms; the first fires saved timers
	ranks        map[string]rankCache
	bytes        int64 // the space's data in the store
	count        int   // players in the store
	keepDays     int
	renames      map[string]string // saved_renames of the program that opened the hub
	pruned       int64             // unix seconds of the last prune
	// Build canvases (canvas.go): saved canvases' cells, and the slots'
	// index with the number filed under each player.
	canvases      map[string]*canvasVal
	dirtyCanvases map[string]bool
	slots         map[string]*slotMeta
	slotOwners    map[string]int
}

type roomVal struct {
	v      expr.Value
	seq    uint64 // hub.seq when it last changed
	from   *Link  // who changed it
	stored int    // bytes in the store
}

type timerVal struct {
	end  int64 // Unix ms; 0: stopped (kept until every room saw it)
	seq  uint64
	from *Link
}

type rankCache struct {
	at   int64 // Unix ms
	rows []logic.SavedRank
}

// MaxTimers caps a space's running saved timers.
const MaxTimers = 4096

// RankCacheMs is how long a saved_ranking() answer is reused.
const RankCacheMs = 5000

type playerRec struct {
	doc     PlayerDoc
	vals    map[string]expr.Value // decoded, by current name
	online  int
	stored  int // bytes in the store; 0 if never written
	renamed []string
}

// open reads the space's room values and sizes up its data.
func (h *Hub) open(p *logic.Program) error {
	defs := map[string]logic.SavedVar{}
	for _, v := range p.SavedVars() {
		if !v.Player {
			defs[v.Name] = v
		}
	}
	renames := p.SavedRenames()
	stored := map[string][]byte{}
	sizes := map[string]int{}
	err := h.st.Scan(RoomPrefix(h.path), func(k string, v []byte) error {
		name := strings.TrimPrefix(k, RoomPrefix(h.path))
		stored[name] = append([]byte{}, v...)
		sizes[name] = len(k) + len(v)
		h.bytes += int64(len(k) + len(v))
		return nil
	})
	if err != nil {
		return err
	}
	err = h.st.Scan(PlayerPrefix(h.path), func(k string, v []byte) error {
		h.bytes += int64(len(k) + len(v))
		h.count++
		return nil
	})
	if err != nil {
		return err
	}
	for _, old := range sortedNames(renames) {
		to := renames[old]
		raw, ok := stored[old]
		if !ok {
			continue
		}
		if _, has := stored[to]; !has {
			stored[to] = raw
			sizes[to] = 0 // not under the new name yet
			h.dirtyRoom[to] = true
			h.reg.log.Info("saved variable renamed", "space", h.path, "from", old, "to", to)
		}
		h.renamedRoom[old] = sizes[old]
		delete(stored, old)
	}
	saved := map[string]bool{}
	for _, n := range p.SavedTimers() {
		saved[n] = true
	}
	err = h.st.Scan(TimerPrefix(h.path), func(k string, v []byte) error {
		name := strings.TrimPrefix(k, TimerPrefix(h.path))
		h.bytes += int64(len(k) + len(v))
		h.timerBytes[name] = len(k) + len(v)
		var m map[string]int64
		if !saved[name] || json.Unmarshal(v, &m) != nil {
			return nil
		}
		h.timers[name] = map[string]*timerVal{}
		for key, end := range m {
			if end > 0 {
				h.timers[name][key] = &timerVal{end: end}
				h.nTimers++
			}
		}
		return nil
	})
	if err != nil {
		return err
	}
	for name, raw := range stored {
		def, ok := defs[name]
		if !ok {
			continue // no longer saved: kept, in case it comes back
		}
		v, err := Decode(raw)
		if err != nil || v.Kind() != def.Init.Kind() {
			h.reg.log.Warn("saved variable reset to its start value: its kind changed", "space", h.path,
				"var", name, "want", def.Init.Kind().String())
			v = def.Init
			h.dirtyRoom[name] = true
		}
		h.room[name] = &roomVal{v: v, stored: sizes[name]}
		h.roomBytes += len(name) + v.Size()
	}
	return h.openCanvases(p)
}

func sortedNames[V any](m map[string]V) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// collect turns the hub's changes into store ops. done(ok) marks them
// written, or dirty again when the write failed.
func (h *Hub) collect() ([]store.Op, func(ok bool)) {
	h.mu.Lock()
	defer h.mu.Unlock()
	canvasOps, canvasDone := h.collectCanvases()
	if len(h.dirtyRoom)+len(h.dirtyPlayers)+len(h.renamedRoom)+len(h.dirtyTimers)+len(canvasOps) == 0 {
		return nil, nil
	}
	ops := canvasOps
	sizes := map[string]int{}
	for old := range h.renamedRoom {
		ops = append(ops, store.Delete(roomKey(h.path, old)))
	}
	for name := range h.dirtyRoom {
		rv := h.room[name]
		if rv == nil {
			continue
		}
		k, b := roomKey(h.path, name), encode(rv.v)
		ops = append(ops, store.Put(k, b))
		sizes["r"+name] = len(k) + len(b)
	}
	for name := range h.dirtyTimers {
		m := map[string]int64{}
		for key, tv := range h.timers[name] {
			if tv.end > 0 {
				m[key] = tv.end
			}
		}
		k := timerKey(h.path, name)
		if len(m) == 0 {
			ops = append(ops, store.Delete(k))
			sizes["t"+name] = 0
			continue
		}
		b, _ := json.Marshal(m)
		ops = append(ops, store.Put(k, b))
		sizes["t"+name] = len(k) + len(b)
	}
	h.forgetStopped()
	now := h.reg.cfg.Now().Unix()
	for key := range h.dirtyPlayers {
		rec := h.players[key]
		if rec == nil {
			continue
		}
		if rec.online > 0 {
			rec.doc.Seen = now
		}
		rec.doc.Vars = map[string]json.RawMessage{}
		for n, v := range rec.vals {
			rec.doc.Vars[n] = encode(v)
		}
		b, err := json.Marshal(rec.doc)
		if err != nil {
			continue
		}
		k := playerKey(h.path, key)
		ops = append(ops, store.Put(k, b))
		sizes["p"+key] = len(k) + len(b)
	}
	room, players, renamed, timers := h.dirtyRoom, h.dirtyPlayers, h.renamedRoom, h.dirtyTimers
	h.dirtyRoom, h.dirtyPlayers, h.renamedRoom = map[string]bool{}, map[string]bool{}, map[string]int{}
	h.dirtyTimers = map[string]bool{}
	return ops, func(ok bool) {
		h.mu.Lock()
		defer h.mu.Unlock()
		canvasDone(ok)
		if !ok {
			for n := range room {
				h.dirtyRoom[n] = true
			}
			for k := range players {
				h.dirtyPlayers[k] = true
			}
			for n, size := range renamed {
				h.renamedRoom[n] = size
			}
			for n := range timers {
				h.dirtyTimers[n] = true
			}
			return
		}
		for n := range timers {
			h.bytes += int64(sizes["t"+n] - h.timerBytes[n])
			h.timerBytes[n] = sizes["t"+n]
		}
		for _, size := range renamed {
			h.bytes -= int64(size)
		}
		for n := range room {
			if rv := h.room[n]; rv != nil {
				h.bytes += int64(sizes["r"+n] - rv.stored)
				rv.stored = sizes["r"+n]
			}
		}
		for k := range players {
			rec := h.players[k]
			if rec == nil {
				continue
			}
			if rec.stored == 0 {
				h.count++
			}
			h.bytes += int64(sizes["p"+k] - rec.stored)
			rec.stored = sizes["p"+k]
			if rec.online == 0 && !h.dirtyPlayers[k] {
				delete(h.players, k)
			}
		}
	}
}

// prune deletes players unseen for keepDays, once a PruneEvery.
func (h *Hub) prune() {
	now := h.reg.cfg.Now().Unix()
	h.mu.Lock()
	if now-h.pruned < int64(PruneEvery.Seconds()) {
		h.mu.Unlock()
		return
	}
	h.pruned = now
	cutoff := now - int64(h.keepDays)*24*60*60
	h.mu.Unlock()
	type gone struct {
		key  string
		size int
	}
	var old []gone
	prefix := PlayerPrefix(h.path)
	err := h.st.Scan(prefix, func(k string, v []byte) error {
		var doc struct {
			Seen int64 `json:"seen"`
		}
		if json.Unmarshal(v, &doc) == nil && doc.Seen < cutoff {
			old = append(old, gone{strings.TrimPrefix(k, prefix), len(k) + len(v)})
		}
		return nil
	})
	if err != nil || len(old) == 0 {
		return
	}
	h.mu.Lock()
	var ops []store.Op
	forgotten := map[string]bool{}
	for _, g := range old {
		if h.players[g.key] != nil {
			continue // here now, or written soon
		}
		ops = append(ops, store.Delete(playerKey(h.path, g.key)))
		forgotten[g.key] = true
		h.bytes -= int64(g.size)
		h.count--
	}
	ops = append(ops, h.pruneSlots(forgotten)...)
	h.mu.Unlock()
	if len(ops) == 0 {
		return
	}
	if err := h.st.Batch(ops); err != nil {
		h.reg.log.Error("saved players not pruned", "space", h.path, "err", err)
		return
	}
	h.reg.log.Info("saved players pruned", "space", h.path, "players", len(ops), "days", h.keepDays)
}

// Usage is a space's saved data: bytes in the store and players kept.
func (h *Hub) Usage() (bytes int64, players int) {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.bytes, h.count
}

// ---- Link: one room's view ----

// Link is one room's logic.Saved.
type Link struct {
	hub      *Hub
	canvases []string // saved canvases of the program
	room     map[string]logic.SavedVar
	player   map[string]logic.SavedVar
	renames  map[string]string
	seen     uint64
	closed   bool
}

var _ logic.Saved = (*Link)(nil)

func newLink(h *Hub, p *logic.Program) *Link {
	l := &Link{hub: h, room: map[string]logic.SavedVar{}, player: map[string]logic.SavedVar{},
		renames: p.SavedRenames(), canvases: p.SavedCanvases()}
	for _, v := range p.SavedVars() {
		if v.Player {
			l.player[v.Name] = v
		} else {
			l.room[v.Name] = v
		}
	}
	h.mu.Lock()
	l.seen = h.seq
	h.links = append(h.links, l)
	h.mu.Unlock()
	return l
}

// Close detaches the room; the last room of a space writes its data.
func (l *Link) Close() {
	if l == nil || l.closed {
		return
	}
	l.closed = true
	h := l.hub
	h.mu.Lock()
	for i, x := range h.links {
		if x == l {
			h.links = append(h.links[:i], h.links[i+1:]...)
			break
		}
	}
	h.mu.Unlock()
	h.reg.detach(h)
}

// Leader implements logic.Saved: the room open longest fires saved timers.
func (l *Link) Leader() bool {
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	return len(h.links) > 0 && h.links[0] == l
}

// Timers implements logic.Saved.
func (l *Link) Timers() map[string]map[string]int64 {
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	out := map[string]map[string]int64{}
	for name, m := range h.timers {
		for k, tv := range m {
			if tv.end > 0 {
				if out[name] == nil {
					out[name] = map[string]int64{}
				}
				out[name][k] = tv.end
			}
		}
	}
	return out
}

// SetTimer implements logic.Saved.
func (l *Link) SetTimer(name, key string, endMs int64) error {
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	m := h.timers[name]
	if m == nil {
		m = map[string]*timerVal{}
		h.timers[name] = m
	}
	tv := m[key]
	running := tv != nil && tv.end > 0
	if endMs > 0 && !running && h.nTimers >= MaxTimers {
		return fmt.Errorf("a space runs at most %d saved timers", MaxTimers)
	}
	if endMs <= 0 && !running {
		return nil
	}
	switch {
	case endMs > 0 && !running:
		h.nTimers++
	case endMs <= 0:
		h.nTimers--
		endMs = 0
	}
	if tv == nil {
		tv = &timerVal{}
		m[key] = tv
	}
	h.seq++
	tv.end, tv.seq, tv.from = endMs, h.seq, l
	h.dirtyTimers[name] = true
	return nil
}

// forgetStopped drops stopped timers every room has seen.
func (h *Hub) forgetStopped() {
	low := h.seq
	for _, l := range h.links {
		low = min(low, l.seen)
	}
	for name, m := range h.timers {
		for k, tv := range m {
			if tv.end == 0 && tv.seq <= low {
				delete(m, k)
			}
		}
		if len(m) == 0 {
			delete(h.timers, name)
		}
	}
}

// Ranking implements logic.Saved: the store's players merged with the ones
// in memory (newer), cached for RankCacheMs.
func (l *Link) Ranking(name string, n int) []logic.SavedRank {
	h := l.hub
	now := h.reg.cfg.Now().UnixMilli()
	h.mu.Lock()
	c, ok := h.ranks[name]
	h.mu.Unlock()
	if !ok || now-c.at >= RankCacheMs {
		c = rankCache{at: now, rows: h.rank(name)}
		h.mu.Lock()
		h.ranks[name] = c
		h.mu.Unlock()
	}
	if n < len(c.rows) {
		return append([]logic.SavedRank(nil), c.rows[:n]...)
	}
	return append([]logic.SavedRank(nil), c.rows...)
}

// MaxRanked is how many players a ranking keeps.
const MaxRanked = contract.MaxListItems

func (h *Hub) rank(name string) []logic.SavedRank {
	prefix := PlayerPrefix(h.path)
	byKey := map[string]logic.SavedRank{}
	_ = h.st.Scan(prefix, func(k string, v []byte) error {
		var doc PlayerDoc
		if json.Unmarshal(v, &doc) != nil {
			return nil
		}
		if raw, ok := doc.Vars[name]; ok {
			var f float64
			if json.Unmarshal(raw, &f) == nil {
				key := strings.TrimPrefix(k, prefix)
				byKey[key] = logic.SavedRank{Key: key, Name: doc.Name, Value: f}
			}
		}
		return nil
	})
	h.mu.Lock()
	for key, rec := range h.players {
		if v, ok := rec.vals[name]; ok {
			if f, isNum := v.Num(); isNum {
				byKey[key] = logic.SavedRank{Key: key, Name: rec.doc.Name, Value: f}
			}
		}
	}
	h.mu.Unlock()
	rows := make([]logic.SavedRank, 0, len(byKey))
	for _, r := range byKey {
		rows = append(rows, r)
	}
	logic.SortRanks(rows)
	if len(rows) > MaxRanked {
		rows = rows[:MaxRanked]
	}
	return rows
}

// Hub is the link's space hub.
func (l *Link) Hub() *Hub { return l.hub }

// Room implements logic.Saved.
func (l *Link) Room() map[string]expr.Value {
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	out := map[string]expr.Value{}
	for name, rv := range h.room {
		if def, ok := l.room[name]; ok && def.Init.Kind() == rv.v.Kind() {
			out[name] = rv.v
		}
	}
	l.seen = h.seq
	return out
}

// Changes implements logic.Saved.
func (l *Link) Changes() []logic.SavedChange {
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.seq == l.seen {
		return nil
	}
	var out []logic.SavedChange
	for name, rv := range h.room {
		if rv.seq > l.seen && rv.from != l {
			if _, ok := l.room[name]; ok {
				out = append(out, logic.SavedChange{Name: name, Value: rv.v})
			}
		}
	}
	for name, m := range h.timers {
		for k, tv := range m {
			if tv.seq > l.seen && tv.from != l {
				out = append(out, logic.SavedChange{Name: name, Timer: true, Key: k, EndMs: tv.end})
			}
		}
	}
	out = l.canvasChanges(out)
	sort.Slice(out, func(i, j int) bool {
		if out[i].Name != out[j].Name {
			return out[i].Name < out[j].Name
		}
		return out[i].Key < out[j].Key
	})
	l.seen = h.seq
	return out
}

// SetRoom implements logic.Saved.
func (l *Link) SetRoom(name string, v expr.Value) error {
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	rv := h.room[name]
	oldSize := 0
	if rv != nil {
		oldSize = len(name) + rv.v.Size()
	}
	newBytes := h.roomBytes - oldSize + len(name) + v.Size()
	if newBytes > logic.MaxSavedRoomBytes {
		return ErrRoomFull
	}
	grow := int64(newBytes - h.roomBytes)
	if grow > 0 && h.bytes+grow > h.maxBytes() {
		return ErrSpaceFull
	}
	if rv == nil {
		rv = &roomVal{}
		h.room[name] = rv
	}
	h.seq++
	rv.v, rv.seq, rv.from = v, h.seq, l
	h.roomBytes = newBytes
	h.dirtyRoom[name] = true
	return nil
}

func (h *Hub) maxBytes() int64 { return int64(h.reg.cfg.MaxMB) << 20 }

// Player implements logic.Saved.
func (l *Link) Player(key, name string) logic.SavedPlayer {
	key = logic.KeyID(key)
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	rec := h.players[key]
	if rec == nil {
		rec = h.loadPlayer(key)
		h.players[key] = rec
	}
	rec.online++
	rec.doc.Name = name
	out := map[string]expr.Value{}
	for n, v := range rec.vals {
		if def, ok := l.player[n]; ok {
			if v.Kind() != def.Init.Kind() {
				h.reg.log.Warn("saved player variable reset to its start value: its kind changed", "space", h.path,
					"var", n, "want", def.Init.Kind().String())
				delete(rec.vals, n)
				h.dirtyPlayers[key] = true
				continue
			}
			out[n] = v
		}
	}
	return logic.SavedPlayer{Vals: out, Known: rec.stored > 0, Seen: rec.doc.Seen}
}

// loadPlayer reads a player's record (renames applied); a new player gets
// an empty one.
func (h *Hub) loadPlayer(key string) *playerRec {
	rec := &playerRec{vals: map[string]expr.Value{}}
	k := playerKey(h.path, key)
	raw, err := h.st.Get(k)
	if err != nil || raw == nil {
		if err != nil {
			h.reg.log.Error("saved player not read", "space", h.path, "err", err)
		}
		return rec
	}
	rec.stored = len(k) + len(raw)
	if err := json.Unmarshal(raw, &rec.doc); err != nil {
		h.reg.log.Warn("saved player unreadable; starting over", "space", h.path, "err", err)
		h.dirtyPlayers[key] = true
		return rec
	}
	for n, raw := range rec.doc.Vars {
		if to, ok := h.renames[n]; ok {
			if _, has := rec.doc.Vars[to]; has {
				h.dirtyPlayers[key] = true
				continue
			}
			n = to
			h.dirtyPlayers[key] = true
		}
		v, err := Decode(raw)
		if err != nil {
			h.dirtyPlayers[key] = true
			continue
		}
		rec.vals[n] = v
	}
	return rec
}

// SetPlayer implements logic.Saved.
func (l *Link) SetPlayer(key, name string, v expr.Value) error {
	key = logic.KeyID(key)
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	rec := h.players[key]
	if rec == nil {
		rec = h.loadPlayer(key)
		h.players[key] = rec
	}
	size := 0
	for n, x := range rec.vals {
		if n != name {
			size += len(n) + x.Size()
		}
	}
	size += len(name) + v.Size()
	if size > logic.MaxSavedPlayerBytes {
		return ErrPlayerFull
	}
	if rec.stored == 0 && h.bytes+int64(size) > h.maxBytes() {
		return ErrSpaceFull
	}
	rec.vals[name] = v
	h.dirtyPlayers[key] = true
	return nil
}

// Left implements logic.Saved: the player's record (with the time of this
// visit) is written soon.
func (l *Link) Left(key string) {
	key = logic.KeyID(key)
	h := l.hub
	h.mu.Lock()
	rec := h.players[key]
	if rec != nil {
		if rec.online > 0 {
			rec.online--
		}
		rec.doc.Seen = h.reg.cfg.Now().Unix()
		h.dirtyPlayers[key] = true
	}
	h.mu.Unlock()
	h.reg.soon()
}
