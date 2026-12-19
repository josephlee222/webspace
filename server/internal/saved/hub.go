package saved

import (
	"encoding/json"
	"sort"
	"strings"
	"sync"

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
	bytes        int64          // the space's data in the store
	count        int            // players in the store
	keepDays     int
	renames      map[string]string // saved_renames of the program that opened the hub
	pruned       int64             // unix seconds of the last prune
}

type roomVal struct {
	v      expr.Value
	seq    uint64 // hub.seq when it last changed
	from   *Link  // who changed it
	stored int    // bytes in the store
}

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
	return nil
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
	if len(h.dirtyRoom)+len(h.dirtyPlayers)+len(h.renamedRoom) == 0 {
		return nil, nil
	}
	var ops []store.Op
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
	room, players, renamed := h.dirtyRoom, h.dirtyPlayers, h.renamedRoom
	h.dirtyRoom, h.dirtyPlayers, h.renamedRoom = map[string]bool{}, map[string]bool{}, map[string]int{}
	return ops, func(ok bool) {
		h.mu.Lock()
		defer h.mu.Unlock()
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
			return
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
	for _, g := range old {
		if h.players[g.key] != nil {
			continue // here now, or written soon
		}
		ops = append(ops, store.Delete(playerKey(h.path, g.key)))
		h.bytes -= int64(g.size)
		h.count--
	}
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
	hub     *Hub
	room    map[string]logic.SavedVar
	player  map[string]logic.SavedVar
	renames map[string]string
	seen    uint64
	closed  bool
}

var _ logic.Saved = (*Link)(nil)

func newLink(h *Hub, p *logic.Program) *Link {
	l := &Link{hub: h, room: map[string]logic.SavedVar{}, player: map[string]logic.SavedVar{},
		renames: p.SavedRenames()}
	for _, v := range p.SavedVars() {
		if v.Player {
			l.player[v.Name] = v
		} else {
			l.room[v.Name] = v
		}
	}
	h.mu.Lock()
	l.seen = h.seq
	h.mu.Unlock()
	return l
}

// Close detaches the room; the last room of a space writes its data.
func (l *Link) Close() {
	if l == nil || l.closed {
		return
	}
	l.closed = true
	l.hub.reg.detach(l.hub)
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
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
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
func (l *Link) Player(key, name string) (map[string]expr.Value, bool) {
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
	return out, rec.stored > 0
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
