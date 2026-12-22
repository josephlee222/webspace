package room

import (
	"slices"

	protogo "github.com/josephlee222/webspace/server/proto"
)

// Interest management and delta snapshots (M4.5).
//
// Each tick a client gets the NearCount nearest avatars at the full tick
// rate and everyone else every FarEvery ticks (5 Hz at 20 Hz). Snapshots are
// deltas against the newest tick the client acknowledged (Input.ack_tick):
// an avatar is sent only when it is new to the client or its state differs
// from what the client can predict. Prediction is dead reckoning: the last
// position the client has, moved by its velocity for the ticks since. So an
// avatar standing still, or walking straight at a steady speed, costs
// nothing after the first update.
//
// The server keeps, per client, what the client knows at each of the last
// viewRing ticks it was sent (its "view"). The client keeps the same: the
// state it applies for tick T is the view of the baseline tick plus the
// snapshot's avatars, minus its removed ids. Each entry remembers the tick
// its state was sent at, which is where dead reckoning starts.
const (
	NearCount = 32
	FarEvery  = 4
	viewRing  = 32
	// PredictTolerance is how far (metres) dead reckoning may drift from
	// the true position before the avatar is sent again.
	PredictTolerance = 0.05
)

type entry struct {
	st    protogo.Avatar
	since uint32 // tick the state was sent at
}

// view is what a client knows after one snapshot; entries sorted by id.
type view struct {
	tick uint32
	ents []entry
}

// observer is one client's delta state.
type observer struct {
	ring    [viewRing]view
	ackTick uint32
	// scratch, reused every tick
	order []ranked
	near  []bool
	send  []protogo.Avatar
	gone  []uint32
}

type ranked struct {
	d   float64
	idx int
}

func (o *observer) ack(tick, now uint32) {
	if tick > o.ackTick && tick <= now {
		o.ackTick = tick
	}
}

// baseline returns the acknowledged view, or nil when the client has to get
// a full snapshot (no ack yet, or the ack is too old to still be kept).
func (o *observer) baseline(tick uint32) *view {
	if o.ackTick == 0 || tick-o.ackTick >= viewRing {
		return nil
	}
	v := &o.ring[o.ackTick%viewRing]
	if v.tick != o.ackTick {
		return nil
	}
	return v
}

// world is the room state one tick sees: every avatar with a state,
// sorted by id, and how to measure distance.
type world struct {
	tick     uint32
	tickRate float64
	bounds   protogo.Bounds
	ids      []uint32
	states   []protogo.Avatar
	pos      [][3]float64 // metres
}

// build makes the snapshot for observer o, who is avatar self (0 when it
// has no state yet) at position at. It returns the snapshot's avatars,
// removed ids and baseline tick; the slices are o's scratch.
func (o *observer) build(w *world, self uint32, at [3]float64, hasPos bool, phase uint32) ([]protogo.Avatar, []uint32, uint32) {
	n := len(w.ids)
	o.order = o.order[:0]
	if cap(o.near) < n {
		o.near = make([]bool, n)
	}
	o.near = o.near[:n]
	for i := range n {
		o.near[i] = false
		if w.ids[i] == self {
			continue
		}
		d := 0.0
		if hasPos {
			p := w.pos[i]
			d = (p[0]-at[0])*(p[0]-at[0]) + (p[1]-at[1])*(p[1]-at[1]) + (p[2]-at[2])*(p[2]-at[2])
		}
		o.order = append(o.order, ranked{d, i})
	}
	if len(o.order) > NearCount {
		slices.SortFunc(o.order, func(a, b ranked) int {
			if a.d != b.d {
				if a.d < b.d {
					return -1
				}
				return 1
			}
			return a.idx - b.idx
		})
		o.order = o.order[:NearCount]
	}
	for _, r := range o.order {
		o.near[r.idx] = true
	}
	farDue := (w.tick+phase)%FarEvery == 0

	base := o.baseline(w.tick)
	var baseEnts []entry
	var baseTick uint32
	if base != nil {
		baseEnts, baseTick = base.ents, base.tick
	}
	next := &o.ring[w.tick%viewRing]
	next.tick = w.tick
	next.ents = next.ents[:0]
	o.send, o.gone = o.send[:0], o.gone[:0]

	j := 0 // walks baseEnts alongside w.ids (both sorted by id)
	for i, id := range w.ids {
		for j < len(baseEnts) && baseEnts[j].st.ID < id {
			o.gone = append(o.gone, baseEnts[j].st.ID)
			j++
		}
		var known *entry
		if j < len(baseEnts) && baseEnts[j].st.ID == id {
			known = &baseEnts[j]
			j++
		}
		if id == self {
			continue // a client's own avatar is only sent as a correction
		}
		cur := entry{st: w.states[i], since: w.tick}
		switch {
		case known == nil:
			// New to this client: always sent.
		case !o.near[i] && !farDue:
			next.ents = append(next.ents, *known) // not due: client keeps what it has
			continue
		case predictable(known, &cur.st, w):
			next.ents = append(next.ents, *known)
			continue
		}
		next.ents = append(next.ents, cur)
		o.send = append(o.send, cur.st)
	}
	for ; j < len(baseEnts); j++ {
		o.gone = append(o.gone, baseEnts[j].st.ID)
	}
	return o.send, o.gone, baseTick
}

// predictable reports whether the client, dead reckoning from known, ends
// up close enough to cur that sending cur is not needed.
func predictable(known *entry, cur *protogo.Avatar, w *world) bool {
	k := &known.st
	if k.Rot != cur.Rot || k.Anim != cur.Anim || k.Flags != cur.Flags || k.Vel != cur.Vel {
		return false
	}
	if k.Pos == cur.Pos && k.Vel == [3]int16{} {
		return true
	}
	dt := float64(w.tick-known.since) / w.tickRate
	from := protogo.DequantizePos(k.Pos, w.bounds)
	to := protogo.DequantizePos(cur.Pos, w.bounds)
	var err2 float64
	for a := range 3 {
		d := from[a] + protogo.DequantizeVel(k.Vel[a])*dt - to[a]
		err2 += d * d
	}
	return err2 <= PredictTolerance*PredictTolerance
}
