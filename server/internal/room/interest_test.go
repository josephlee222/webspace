package room

import (
	"math"
	"math/rand/v2"
	"testing"
	"time"

	flatbuffers "github.com/google/flatbuffers/go"

	protogo "github.com/josephlee222/webspace/server/proto"
)

var box = protogo.Bounds{Min: [3]float64{-256, -64, -256}, Max: [3]float64{256, 192, 256}}

// sim drives n avatars and one observer per avatar through ticks without
// goroutines, and mirrors what a client does with the snapshots.
type sim struct {
	w      world
	obs    []observer
	known  []map[uint32]entry // client-side view per observer
	vel    [][3]float64       // m/s
	pos    [][3]float64
	bytes  []int
	b      *flatbuffers.Builder
	rng    *rand.Rand
	turnEv int // ticks between direction changes
}

func newSim(n int) *sim {
	s := &sim{
		w:   world{tickRate: 20, bounds: box},
		obs: make([]observer, n), known: make([]map[uint32]entry, n),
		vel: make([][3]float64, n), pos: make([][3]float64, n), bytes: make([]int, n),
		b: flatbuffers.NewBuilder(4096), rng: rand.New(rand.NewPCG(1, 2)), turnEv: 60,
	}
	for i := range n {
		s.known[i] = map[uint32]entry{}
		s.pos[i] = [3]float64{s.rng.Float64()*60 - 30, 0, s.rng.Float64()*60 - 30}
		s.turn(i)
	}
	return s
}

func (s *sim) turn(i int) {
	a := s.rng.Float64() * 2 * math.Pi
	speed := []float64{0, 1.6, 4.5}[s.rng.IntN(3)]
	s.vel[i] = [3]float64{math.Cos(a) * speed, 0, math.Sin(a) * speed}
}

func (s *sim) state(i int) protogo.Avatar {
	q := protogo.QuantizePos(s.pos[i], box)
	return protogo.Avatar{
		ID: uint32(i + 1), Pos: q,
		Vel:  [3]int16{protogo.QuantizeVel(s.vel[i][0]), 0, protogo.QuantizeVel(s.vel[i][2])},
		Rot:  protogo.QuantizeRot([4]float64{0, math.Sin(math.Atan2(s.vel[i][0], s.vel[i][2]) / 2), 0, math.Cos(math.Atan2(s.vel[i][0], s.vel[i][2]) / 2)}),
		Anim: uint8(map[bool]int{true: 1, false: 0}[s.vel[i] != [3]float64{}]),
	}
}

// step advances one tick: moves avatars, builds every observer's snapshot,
// applies it client-side, and acks it (as Input.ack_tick would, one tick late).
func (s *sim) step(t *testing.T) {
	s.w.tick++
	n := len(s.pos)
	s.w.ids, s.w.states, s.w.pos = s.w.ids[:0], s.w.states[:0], s.w.pos[:0]
	for i := range n {
		if s.rng.IntN(s.turnEv) == 0 {
			s.turn(i)
		}
		for a := range 3 {
			s.pos[i][a] += s.vel[i][a] / 20
		}
		st := s.state(i)
		s.w.ids = append(s.w.ids, st.ID)
		s.w.states = append(s.w.states, st)
		s.w.pos = append(s.w.pos, protogo.DequantizePos(st.Pos, box))
	}
	for i := range n {
		o := &s.obs[i]
		avatars, removed, baseline := o.build(&s.w, uint32(i+1), s.w.pos[i], true, uint32(i+1))
		frame := protogo.EncodeSnapshot(s.b, protogo.Snapshot{Tick: s.w.tick, Baseline: baseline, Avatars: avatars, Removed: removed})
		s.bytes[i] += len(frame) + 4 // WebSocket header
		// Client side: start from the baseline view (or empty), apply.
		next := map[uint32]entry{}
		if baseline != 0 {
			for id, e := range s.known[i] {
				next[id] = e
			}
		}
		for _, id := range removed {
			delete(next, id)
		}
		for _, a := range avatars {
			next[a.ID] = entry{st: a, since: s.w.tick}
		}
		s.known[i] = next
		o.ack(s.w.tick, s.w.tick)
	}
}

// predicted is where observer i's client shows avatar id now.
func (s *sim) predicted(i int, id uint32) ([3]float64, bool) {
	e, ok := s.known[i][id]
	if !ok {
		return [3]float64{}, false
	}
	p := protogo.DequantizePos(e.st.Pos, box)
	dt := float64(s.w.tick-e.since) / 20
	for a := range 3 {
		p[a] += protogo.DequantizeVel(e.st.Vel[a]) * dt
	}
	return p, true
}

func TestDeltaViewMatchesTruthForNearAvatars(t *testing.T) {
	s := newSim(60)
	for range 200 {
		s.step(t)
	}
	// Every observer knows every other avatar; the nearest 32 are within
	// tolerance (plus quantisation) of the truth; far ones within 5 Hz drift.
	for i := range s.pos {
		if len(s.known[i]) != len(s.pos)-1 {
			t.Fatalf("observer %d knows %d avatars", i, len(s.known[i]))
		}
		for j := range s.pos {
			if j == i {
				continue
			}
			p, _ := s.predicted(i, uint32(j+1))
			truth := protogo.DequantizePos(protogo.QuantizePos(s.pos[j], box), box)
			if d := dist(p, truth); d > 4.5*float64(FarEvery)/20+PredictTolerance+0.01 {
				t.Fatalf("observer %d sees %d off by %.3f m", i, j, d)
			}
		}
	}
}

func TestNearAvatarsTrackClosely(t *testing.T) {
	s := newSim(10) // all near
	for range 100 {
		s.step(t)
		for j := 1; j < len(s.pos); j++ {
			p, ok := s.predicted(0, uint32(j+1))
			truth := protogo.DequantizePos(protogo.QuantizePos(s.pos[j], box), box)
			if !ok || dist(p, truth) > PredictTolerance+0.01 {
				t.Fatalf("tick %d: avatar %d off by %.3f", s.w.tick, j, dist(p, truth))
			}
		}
	}
}

func TestRemovedWhenAvatarLeaves(t *testing.T) {
	s := newSim(3)
	s.step(t)
	s.step(t)
	// Avatar 3 leaves: the next delta lists it as removed.
	s.pos, s.vel = s.pos[:2], s.vel[:2]
	s.obs, s.known, s.bytes = s.obs[:2], s.known[:2], s.bytes[:2]
	s.step(t)
	if _, ok := s.known[0][3]; ok {
		t.Fatal("observer still knows avatar 3")
	}
}

func TestBandwidth100Walkers(t *testing.T) {
	for _, tc := range []struct {
		name   string
		turnEv int
	}{{"turn every 3 s", 60}, {"turn every tick (worst case)", 1}} {
		t.Run(tc.name, func(t *testing.T) { bandwidth(t, tc.turnEv) })
	}
}

func bandwidth(t *testing.T, turnEv int) {
	s := newSim(100)
	s.turnEv = turnEv
	const seconds = 10
	for range 20 * seconds {
		s.step(t)
	}
	worst, total := 0, 0
	for _, b := range s.bytes {
		total += b
		worst = max(worst, b)
	}
	avg := float64(total) / float64(len(s.bytes)) / seconds
	t.Logf("100 walkers: %.1f KB/s per client on average, worst %.1f KB/s", avg/1024, float64(worst)/seconds/1024)
	if float64(worst)/seconds > 25*1024 {
		t.Fatalf("worst client gets %.1f KB/s, over the 25 KB/s budget", float64(worst)/seconds/1024)
	}
}

func TestMoverRefusesTeleportHack(t *testing.T) {
	var m mover
	now := time.Unix(1000, 0)
	m.start(now)
	a := [3]float64{0, 0, 0}
	// Honest running: 4.5 m/s in 50 ms steps for 10 s.
	for i := range 200 {
		now = now.Add(50 * time.Millisecond)
		b := [3]float64{float64(i+1) * 4.5 / 20, 0, 0}
		if !m.allow(now, a, b, false, 10) {
			t.Fatalf("honest step %d refused", i)
		}
		a = b
	}
	// Jumping 50 m in one step is refused.
	now = now.Add(50 * time.Millisecond)
	if m.allow(now, a, [3]float64{a[0] + 50, 0, 0}, false, 10) {
		t.Fatal("50 m hop allowed")
	}
	// Flagged teleports work, but not twice within the cooldown.
	if !m.allow(now, a, [3]float64{100, 0, 100}, true, 10) {
		t.Fatal("teleport refused")
	}
	if m.allow(now.Add(time.Second), a, [3]float64{-100, 0, 0}, true, 10) {
		t.Fatal("second teleport within cooldown allowed")
	}
	// Falling fast is fine; flying up fast is not.
	now = now.Add(5 * time.Second)
	if !m.allow(now.Add(50*time.Millisecond), [3]float64{0, 50, 0}, [3]float64{0, 48, 0}, false, 10) {
		t.Fatal("fall refused")
	}
	if m.allow(now.Add(100*time.Millisecond), [3]float64{0, 0, 0}, [3]float64{0, 30, 0}, false, 10) {
		t.Fatal("30 m climb allowed")
	}
}

func TestBucket(t *testing.T) {
	var b bucket
	now := time.Unix(0, 0)
	for i := range 3 {
		if !b.take(now, 2, 3) {
			t.Fatalf("burst %d refused", i)
		}
	}
	if b.take(now, 2, 3) {
		t.Fatal("over burst allowed")
	}
	if !b.take(now.Add(500*time.Millisecond), 2, 3) {
		t.Fatal("refill refused")
	}
}

func dist(a, b [3]float64) float64 {
	return math.Sqrt((a[0]-b[0])*(a[0]-b[0]) + (a[1]-b[1])*(a[1]-b[1]) + (a[2]-b[2])*(a[2]-b[2]))
}
