package saved

import (
	"bytes"
	"compress/flate"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"sort"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/store"
)

// Build canvases in the store (0.4.0 M20.12): the cells of canvases named
// in saved ("c" keys), and slots, copies of builds by a text key ("s"
// keys). Both are run-length cells, deflated. Slots are read from the
// store when a rule asks for one; only a small index stays in memory.

func canvasKey(space, name string) string { return "c\x00" + space + "\x00" + name }
func slotKey(space, slot string) string   { return "s\x00" + space + "\x00" + slot }

// CanvasPrefix and SlotPrefix are the store prefixes of a space's canvases
// and slots.
func CanvasPrefix(space string) string { return "c\x00" + space + "\x00" }
func SlotPrefix(space string) string   { return "s\x00" + space + "\x00" }

// MaxCanvasBytes caps one saved canvas in the store (deflated).
const MaxCanvasBytes = 64 << 10

// ErrSlotsFull and friends refuse a canvas_store.
var (
	ErrSlotTooBig    = fmt.Errorf("a slot is limited to %d bytes stored", logic.MaxSlotBytes)
	ErrSlotsFull     = fmt.Errorf("a space keeps at most %d slots", logic.MaxSlots)
	ErrPlayerSlots   = fmt.Errorf("a player keeps at most %d slots", logic.MaxPlayerSlots)
	errSlotUnreadble = errors.New("slot unreadable")
	// ErrNoBuild: no saved canvas or slot by that name.
	ErrNoBuild = errors.New("no saved")
)

type canvasVal struct {
	cells  []byte // run-length
	seq    uint64
	from   *Link
	stored int // bytes in the store
}

// slotMeta is what the hub keeps in memory about a slot.
type slotMeta struct {
	owner   string
	savedAt int64
	size    [3]int
	stored  int    // bytes in the store; 0 if not written yet
	pending []byte // record to write (dirty), or nil
	dropped bool   // to delete
}

func deflate(b []byte) []byte {
	var out bytes.Buffer
	w, _ := flate.NewWriter(&out, flate.BestCompression)
	_, _ = w.Write(b)
	_ = w.Close()
	return out.Bytes()
}

func inflate(b []byte, limit int) ([]byte, error) {
	r := flate.NewReader(bytes.NewReader(b))
	defer r.Close()
	out, err := io.ReadAll(io.LimitReader(r, int64(limit)+1))
	if err != nil {
		return nil, err
	}
	if len(out) > limit {
		return nil, errors.New("too large")
	}
	return out, nil
}

// maxRLE bounds a canvas's run-length cells (two bytes a cell at worst),
// with PackCanvas's size in front.
const maxRLE = 3 + 2*contract.MaxCanvasCells

// slot records: version 1, size (3 bytes), saved at (int64), owner (length
// byte and text), then the deflated run-length cells.
func encodeSlot(s logic.SavedSlot) []byte {
	var b bytes.Buffer
	b.WriteByte(1)
	b.Write([]byte{byte(s.Size[0]), byte(s.Size[1]), byte(s.Size[2])})
	_ = binary.Write(&b, binary.LittleEndian, s.SavedAt)
	b.WriteByte(byte(len(s.Owner)))
	b.WriteString(s.Owner)
	b.Write(deflate(s.Cells))
	return b.Bytes()
}

func decodeSlotHead(raw []byte) (logic.SavedSlot, int, error) {
	if len(raw) < 13 || raw[0] != 1 {
		return logic.SavedSlot{}, 0, errSlotUnreadble
	}
	s := logic.SavedSlot{Size: [3]int{int(raw[1]), int(raw[2]), int(raw[3])},
		SavedAt: int64(binary.LittleEndian.Uint64(raw[4:]))}
	n := int(raw[12])
	if len(raw) < 13+n {
		return logic.SavedSlot{}, 0, errSlotUnreadble
	}
	s.Owner = string(raw[13 : 13+n])
	return s, 13 + n, nil
}

func decodeSlot(raw []byte) (logic.SavedSlot, error) {
	s, at, err := decodeSlotHead(raw)
	if err != nil {
		return s, err
	}
	if s.Cells, err = inflate(raw[at:], maxRLE); err != nil {
		return s, errSlotUnreadble
	}
	return s, nil
}

// openCanvases reads the saved canvases and the slot index (called by open).
func (h *Hub) openCanvases(p *logic.Program) error {
	h.canvases = map[string]*canvasVal{}
	h.dirtyCanvases = map[string]bool{}
	h.slots = map[string]*slotMeta{}
	h.slotOwners = map[string]int{}
	err := h.st.Scan(CanvasPrefix(h.path), func(k string, v []byte) error {
		h.bytes += int64(len(k) + len(v))
		cells, err := inflate(v, maxRLE)
		if err != nil {
			h.reg.log.Warn("saved canvas unreadable; it starts over", "space", h.path, "key", k)
			return nil
		}
		h.canvases[strings.TrimPrefix(k, CanvasPrefix(h.path))] = &canvasVal{cells: cells, stored: len(k) + len(v)}
		return nil
	})
	if err != nil {
		return err
	}
	return h.st.Scan(SlotPrefix(h.path), func(k string, v []byte) error {
		h.bytes += int64(len(k) + len(v))
		s, _, err := decodeSlotHead(v)
		if err != nil {
			return nil // left for wsd data canvas clear
		}
		name := strings.TrimPrefix(k, SlotPrefix(h.path))
		h.slots[name] = &slotMeta{owner: s.Owner, savedAt: s.SavedAt, size: s.Size, stored: len(k) + len(v)}
		if s.Owner != "" {
			h.slotOwners[s.Owner]++
		}
		return nil
	})
}

// collectCanvases adds the canvas and slot writes to a flush; the
// returned func settles sizes once written (or marks them dirty again).
func (h *Hub) collectCanvases() ([]store.Op, func(ok bool)) {
	var ops []store.Op
	sizes := map[string]int{}
	canvases := h.dirtyCanvases
	h.dirtyCanvases = map[string]bool{}
	for name := range canvases {
		cv := h.canvases[name]
		k, b := canvasKey(h.path, name), deflate(cv.cells)
		ops = append(ops, store.Put(k, b))
		sizes[name] = len(k) + len(b)
	}
	type slotOp struct {
		name    string
		size    int
		record  []byte
		dropped bool
	}
	var slots []slotOp
	for name, m := range h.slots {
		switch {
		case m.dropped:
			ops = append(ops, store.Delete(slotKey(h.path, name)))
			slots = append(slots, slotOp{name: name, dropped: true})
		case m.pending != nil:
			k := slotKey(h.path, name)
			ops = append(ops, store.Put(k, m.pending))
			slots = append(slots, slotOp{name: name, size: len(k) + len(m.pending), record: m.pending})
			m.pending = nil
		}
	}
	return ops, func(ok bool) {
		if !ok {
			for n := range canvases {
				h.dirtyCanvases[n] = true
			}
			for _, s := range slots {
				if m := h.slots[s.name]; m != nil && !s.dropped && m.pending == nil {
					m.pending = s.record
				}
			}
			return
		}
		for n := range canvases {
			if cv := h.canvases[n]; cv != nil {
				h.bytes += int64(sizes[n] - cv.stored)
				cv.stored = sizes[n]
			}
		}
		for _, s := range slots {
			m := h.slots[s.name]
			if m == nil {
				continue
			}
			if s.dropped {
				if m.dropped { // not stored again meanwhile
					h.bytes -= int64(m.stored)
					delete(h.slots, s.name)
				}
				continue
			}
			h.bytes += int64(s.size - m.stored)
			m.stored = s.size
		}
	}
}

// pruneSlots deletes the slots filed under players the store forgot.
func (h *Hub) pruneSlots(gone map[string]bool) []store.Op {
	var ops []store.Op
	for name, m := range h.slots {
		if m.owner != "" && gone[m.owner] && !m.dropped {
			m.dropped, m.pending = true, nil
			h.slotOwners[m.owner]--
			ops = append(ops, store.Delete(slotKey(h.path, name)))
		}
	}
	return ops
}

// ---- Link ----

// Canvases implements logic.Saved.
func (l *Link) Canvases() map[string][]byte {
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	out := map[string][]byte{}
	for _, n := range l.canvases {
		if cv := h.canvases[n]; cv != nil {
			out[n] = append([]byte(nil), cv.cells...)
		}
	}
	return out
}

// SetCanvas implements logic.Saved.
func (l *Link) SetCanvas(name string, packed []byte) error {
	cells := packed
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	if len(cells) > maxRLE {
		return fmt.Errorf("canvas %s: more than %d bytes of cells", name, maxRLE)
	}
	cv := h.canvases[name]
	if cv == nil {
		if h.bytes+int64(len(cells)) > h.maxBytes() {
			return ErrSpaceFull
		}
		cv = &canvasVal{}
		h.canvases[name] = cv
	}
	h.seq++
	cv.cells, cv.seq, cv.from = append([]byte(nil), cells...), h.seq, l
	h.dirtyCanvases[name] = true
	h.reg.soon()
	return nil
}

// canvasChanges are the saved canvases other rooms changed since seen
// (called by Changes with the lock held).
func (l *Link) canvasChanges(out []logic.SavedChange) []logic.SavedChange {
	h := l.hub
	for _, n := range l.canvases {
		if cv := h.canvases[n]; cv != nil && cv.seq > l.seen && cv.from != l {
			out = append(out, logic.SavedChange{Name: n, Canvas: true, Cells: append([]byte(nil), cv.cells...)})
		}
	}
	return out
}

// Slot implements logic.Saved: from memory when not written yet, else from
// the store.
func (l *Link) Slot(key string) (logic.SavedSlot, bool) {
	h := l.hub
	h.mu.Lock()
	m := h.slots[key]
	if m == nil || m.dropped {
		h.mu.Unlock()
		return logic.SavedSlot{}, false
	}
	raw := m.pending
	h.mu.Unlock()
	if raw == nil {
		var err error
		if raw, err = h.st.Get(slotKey(h.path, key)); err != nil || raw == nil {
			if err != nil {
				h.reg.log.Error("slot not read", "space", h.path, "err", err)
			}
			return logic.SavedSlot{}, false
		}
	}
	s, err := decodeSlot(raw)
	if err != nil {
		return logic.SavedSlot{}, false
	}
	return s, true
}

// SetSlot implements logic.Saved.
func (l *Link) SetSlot(key string, s logic.SavedSlot) error {
	rec := encodeSlot(s)
	if len(rec) > logic.MaxSlotBytes {
		return ErrSlotTooBig
	}
	h := l.hub
	h.mu.Lock()
	defer h.mu.Unlock()
	m := h.slots[key]
	if m == nil || m.dropped {
		live := 0
		for _, x := range h.slots {
			if !x.dropped {
				live++
			}
		}
		if live >= logic.MaxSlots {
			return ErrSlotsFull
		}
		if h.bytes+int64(len(rec)) > h.maxBytes() {
			return ErrSpaceFull
		}
	}
	if s.Owner != "" && (m == nil || m.dropped || m.owner != s.Owner) && h.slotOwners[s.Owner] >= logic.MaxPlayerSlots {
		return ErrPlayerSlots
	}
	if m == nil {
		m = &slotMeta{}
		h.slots[key] = m
	}
	if !m.dropped && m.owner != "" {
		h.slotOwners[m.owner]--
	}
	if s.Owner != "" {
		h.slotOwners[s.Owner]++
	}
	m.owner, m.savedAt, m.size, m.pending, m.dropped = s.Owner, s.SavedAt, s.Size, rec, false
	h.reg.soon()
	return nil
}

// DropSlot implements logic.Saved.
func (l *Link) DropSlot(key string) error {
	l.hub.dropSlot(key)
	return nil
}

// dropSlot deletes a slot (written out with the next flush); false if
// there was none.
func (h *Hub) dropSlot(key string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	m := h.slots[key]
	if m == nil || m.dropped {
		return false
	}
	if m.owner != "" {
		h.slotOwners[m.owner]--
	}
	m.dropped, m.pending = true, nil
	h.reg.soon()
	return true
}

// ---- wsd data canvas ----

// CanvasInfo is a saved canvas or slot, for wsd data canvas list.
type CanvasInfo struct {
	Kind    string `json:"kind"` // "canvas" or "slot"
	Name    string `json:"name"`
	Size    [3]int `json:"size,omitempty"`
	Count   int    `json:"count"` // filled cells
	Owner   string `json:"owner,omitempty"`
	SavedAt int64  `json:"saved_at,omitempty"`
	Bytes   int    `json:"bytes"`
}

func filled(rle []byte) int {
	n := 0
	for i := 0; i+1 < len(rle); i += 2 {
		if rle[i+1] != 0 {
			n += int(rle[i]) + 1
		}
	}
	return n
}

// Canvases lists a space's saved canvases and slots.
func (d *Data) Canvases(space string) ([]CanvasInfo, error) {
	if err := d.flush(); err != nil {
		return nil, err
	}
	st, err := d.peek()
	if err != nil || st == nil {
		return []CanvasInfo{}, err
	}
	out := []CanvasInfo{}
	err = st.Scan(CanvasPrefix(space), func(k string, v []byte) error {
		info := CanvasInfo{Kind: "canvas", Name: strings.TrimPrefix(k, CanvasPrefix(space)), Bytes: len(k) + len(v)}
		if raw, err := inflate(v, maxRLE); err == nil {
			if size, cells, err := logic.UnpackCanvas(raw); err == nil {
				info.Size, info.Count = size, countFilled(cells)
			}
		}
		out = append(out, info)
		return nil
	})
	if err != nil {
		return nil, err
	}
	err = st.Scan(SlotPrefix(space), func(k string, v []byte) error {
		info := CanvasInfo{Kind: "slot", Name: strings.TrimPrefix(k, SlotPrefix(space)), Bytes: len(k) + len(v)}
		if s, err := decodeSlot(v); err == nil {
			info.Size, info.Owner, info.SavedAt, info.Count = s.Size, s.Owner, s.SavedAt, filled(s.Cells)
		}
		out = append(out, info)
		return nil
	})
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].Kind != out[j].Kind {
			return out[i].Kind < out[j].Kind
		}
		return out[i].Name < out[j].Name
	})
	return out, err
}

func countFilled(cells []byte) int {
	n := 0
	for _, c := range cells {
		if c != 0 {
			n++
		}
	}
	return n
}

// CanvasCells returns a saved canvas's or slot's cells (one byte each,
// x + size_x * (z + size_z * y)) and its size.
func (d *Data) CanvasCells(space, kind, name string) ([]byte, [3]int, error) {
	if err := d.flush(); err != nil {
		return nil, [3]int{}, err
	}
	st, err := d.peek()
	if err != nil {
		return nil, [3]int{}, err
	}
	if st == nil {
		return nil, [3]int{}, ErrNothingSaved
	}
	key := canvasKey(space, name)
	if kind == "slot" {
		key = slotKey(space, name)
	}
	raw, err := st.Get(key)
	if err != nil {
		return nil, [3]int{}, err
	}
	if raw == nil {
		return nil, [3]int{}, fmt.Errorf("%w %s %q", ErrNoBuild, kind, name)
	}
	if kind == "slot" {
		s, err := decodeSlot(raw)
		if err != nil {
			return nil, [3]int{}, err
		}
		cells, err := logic.DecodeCells(s.Cells, s.Size[0]*s.Size[1]*s.Size[2])
		return cells, s.Size, err
	}
	packed, err := inflate(raw, maxRLE)
	if err != nil {
		return nil, [3]int{}, err
	}
	size, cells, err := logic.UnpackCanvas(packed)
	return cells, size, err
}

// ClearCanvas deletes a saved canvas or slot. While the space is open a
// slot is dropped through its rooms' hub (so no room writes it back), and
// a saved canvas is refused: clear it in the room instead (it is live).
func (d *Data) ClearCanvas(space, kind, name string) error {
	if h := d.hub(space); h != nil {
		if kind != "slot" {
			return ErrInUse
		}
		if !h.dropSlot(name) {
			return fmt.Errorf("%w slot %q", ErrNoBuild, name)
		}
		return d.flush()
	}
	st, err := d.store()
	if err != nil {
		return err
	}
	key := canvasKey(space, name)
	if kind == "slot" {
		key = slotKey(space, name)
	}
	raw, err := st.Get(key)
	if err != nil {
		return err
	}
	if raw == nil {
		return fmt.Errorf("%w %s %q", ErrNoBuild, kind, name)
	}
	return st.Batch([]store.Op{store.Delete(key)})
}
