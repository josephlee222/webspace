package room

import (
	"math"
	"math/rand/v2"
	"slices"
	"strconv"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	protogo "github.com/josephlee222/webspace/server/proto"
)

// Stand-in players: extra people in a creator's draft who run between the
// zones, coins and buttons, so one person can try a game made for several
// ("Try a round", docs/creating.md). The room moves them itself. To the rules
// and to everyone's app they are players like any other; they take no seat,
// save nothing, and leave with the last real person.

const (
	standInSpeed = 3.6                    // m/s, a little under an avatar's run
	standInRest  = 700 * time.Millisecond // between two places
	standInStay  = 3 * time.Second        // in a zone, and up to twice as long
	standInFall  = 12.0                   // m/s down (a jump down a ledge looks like one)
	animIdle     = 0                      // AvatarState.anim: AvatarController.State
	animRun      = 2                      //
	flagOnFloor  = 1                      // AvatarState.flags bit 0
	standInGroup = 0.8                    // metres apart where they arrive
	standInTries = 4                      // places tried when there is no way to the first
	standInTurn  = 10.0                   // rad/s
	standInCheck = 250 * time.Millisecond // how often one with nowhere to go looks again
)

// standInLooks are the built-in avatars they wear, in turn.
var standInLooks = []string{"builtin:bo", "builtin:cy", "builtin:dee", "builtin:ada"}

// Place is a spawn point: where it stands and which way it looks (radians
// about +Y; 0 is towards -Z).
type Place struct {
	Pos [3]float64
	Yaw float64
}

// standIn is what the room keeps of one: a walk along route.
type standIn struct {
	pos   [3]float64
	yaw   float64
	route [][3]float64
	goal  logic.Spot
	next  time.Time // when it picks a new place
}

// SetStandIns asks for n stand-in players in space's rooms, open and to come
// (0: none). They are there while a real person is.
func (m *Manager) SetStandIns(space string, n int) {
	n = min(max(n, 0), contract.MaxStandIns)
	m.mu.Lock()
	if n == 0 {
		delete(m.standIns, space)
	} else {
		m.standIns[space] = n
	}
	rooms := append([]*Room(nil), m.rooms[space]...)
	m.mu.Unlock()
	for _, r := range rooms {
		r.post(event{kind: evDo, do: func() { r.wantStandIns = n }})
	}
}

// people counts the real ones.
func (r *Room) people() int { return len(r.clients) - r.standIns }

// updateStandIns brings their number in line and moves them; every tick.
func (r *Room) updateStandIns(now time.Time) {
	want := r.wantStandIns
	if r.engine == nil || r.people() == 0 {
		want = 0
	}
	for r.standIns < want {
		r.addStandIn(now)
	}
	for i := len(r.clients) - 1; i >= 0 && r.standIns > want; i-- {
		if r.clients[i].standIn != nil {
			r.remove(r.clients[i])
		}
	}
	if r.standIns == 0 {
		return
	}
	dt := 1 / float64(r.mgr.opt.TickRate)
	for _, c := range slices.Clone(r.clients) {
		if c.standIn != nil {
			r.moveStandIn(c, now, dt)
		}
	}
}

func (r *Room) addStandIn(now time.Time) {
	if r.places == nil {
		r.places = map[string]Place{}
		if load := r.mgr.opt.Places; load != nil {
			r.places = load(r.space.Path)
		}
	}
	n := 1
	for slices.ContainsFunc(r.clients, func(c *Client) bool { return c.standIn != nil && c.Name == standInName(n) }) {
		n++
	}
	c := NewClient("", standInName(n), standInLooks[(n-1)%len(standInLooks)], 1)
	c.Protocol = CanvasProtocol
	home := r.places[""]
	c.standIn = &standIn{pos: beside(home.Pos, n), yaw: home.Yaw, next: now.Add(standInRest)}
	r.standIns++
	r.enter(c, now)
	r.place(c, 0, [3]float64{})
}

func standInName(n int) string { return "Stand-in " + strconv.Itoa(n) }

// beside is a point next to p for the nth of them, so they don't stand in
// each other or in the person.
func beside(p [3]float64, n int) [3]float64 {
	a := float64(n) * 2.4
	p[0] += standInGroup * math.Sin(a)
	p[2] += standInGroup * math.Cos(a)
	return p
}

// sendStandIn is the room's teleport for one of them: an app would jump to
// the spawn point it names.
func (r *Room) sendStandIn(c *Client, spawn string, now time.Time) {
	at, ok := r.places[spawn]
	if !ok {
		return
	}
	s := c.standIn
	s.pos, s.yaw, s.route = beside(at.Pos, int(c.id)), at.Yaw, nil
	s.next = now.Add(standInRest)
	r.place(c, animIdle, [3]float64{})
}

// moveStandIn walks one on by dt seconds, and gives it something new to do
// when it is there.
func (r *Room) moveStandIn(c *Client, now time.Time, dt float64) {
	s := c.standIn
	if len(s.route) == 0 {
		if now.Before(s.next) {
			return
		}
		r.sendOff(c, now)
		if len(s.route) == 0 {
			return
		}
	}
	was, left := s.pos, standInSpeed*dt
	for left > 0 && len(s.route) > 0 {
		to := s.route[0]
		dx, dy, dz := to[0]-s.pos[0], to[1]-s.pos[1], to[2]-s.pos[2]
		d := math.Hypot(dx, dz)
		if d <= left {
			s.pos, s.route = to, s.route[1:]
			left -= d
			continue
		}
		k := left / d
		s.pos[0] += dx * k
		s.pos[2] += dz * k
		s.pos[1] += math.Max(dy*k, -standInFall*dt)
		s.yaw = turnTo(s.yaw, math.Atan2(-dx, -dz), standInTurn*dt)
		left = 0
	}
	if len(s.route) == 0 {
		r.arrived(c, now)
		r.place(c, animIdle, [3]float64{})
		return
	}
	r.place(c, animRun, [3]float64{(s.pos[0] - was[0]) / dt, (s.pos[1] - was[1]) / dt, (s.pos[2] - was[2]) / dt})
}

// sendOff picks somewhere to go: mostly a zone or something to touch,
// sometimes a button.
func (r *Room) sendOff(c *Client, now time.Time) {
	s := c.standIn
	s.next = now.Add(standInCheck)
	spots := r.engine.Spots(r.rnd)
	for range min(standInTries, len(spots)) {
		sp := pickSpot(spots, s.pos, r.rnd)
		if way, err := r.engine.Route(s.pos, sp.Pos); err == nil {
			s.route, s.goal = way, sp
			return
		}
	}
}

// pickSpot chooses by what a player would do: a kind first (so 64 coins don't
// drown out one zone), then one of the nearer ones of that kind.
func pickSpot(spots []logic.Spot, from [3]float64, rnd *rand.Rand) logic.Spot {
	weight := map[logic.SpotKind]float64{logic.SpotZone: 5, logic.SpotTouch: 4, logic.SpotPress: 1}
	total := 0.0
	byKind := map[logic.SpotKind][]logic.Spot{}
	for _, sp := range spots {
		if len(byKind[sp.Kind]) == 0 {
			total += weight[sp.Kind]
		}
		byKind[sp.Kind] = append(byKind[sp.Kind], sp)
	}
	at := rnd.Float64() * total
	var of []logic.Spot
	for _, k := range []logic.SpotKind{logic.SpotZone, logic.SpotTouch, logic.SpotPress} {
		if of = byKind[k]; len(of) > 0 {
			if at -= weight[k]; at < 0 {
				break
			}
		}
	}
	if len(of) == 0 { // rounding at the very end
		return spots[len(spots)-1]
	}
	a, b := of[rnd.IntN(len(of))], of[rnd.IntN(len(of))]
	if far(from, b.Pos) < far(from, a.Pos) {
		return b
	}
	return a
}

func far(a, b [3]float64) float64 { return math.Hypot(a[0]-b[0], a[2]-b[2]) }

// arrived: it presses what it came for, or stays in the zone a while.
func (r *Room) arrived(c *Client, now time.Time) {
	s := c.standIn
	switch s.goal.Kind {
	case logic.SpotZone:
		s.next = now.Add(standInStay + time.Duration(r.rnd.Int64N(int64(standInStay))))
	case logic.SpotTouch:
		s.next = now
	case logic.SpotPress:
		s.next = now.Add(standInRest)
		r.engine.Move(c.id, s.pos)
		_ = r.engine.Interact(c.id, s.goal.Name, -1) // too far or gone: it goes elsewhere
	}
}

// place writes where one is into its avatar state, as an app's Input would.
func (r *Room) place(c *Client, anim uint8, vel [3]float64) {
	s := c.standIn
	c.state = protogo.Avatar{ID: c.id, Pos: protogo.QuantizePos(s.pos, r.space.Bounds), Anim: anim, Flags: flagOnFloor,
		Rot: protogo.QuantizeRot([4]float64{0, math.Sin(s.yaw / 2), 0, math.Cos(s.yaw / 2)}),
		Vel: [3]int16{protogo.QuantizeVel(vel[0]), protogo.QuantizeVel(vel[1]), protogo.QuantizeVel(vel[2])}}
	c.hasState = true
	r.engine.Move(c.id, s.pos)
}

// turnTo turns yaw a towards b by at most most radians, the short way.
func turnTo(a, b, most float64) float64 {
	d := math.Remainder(b-a, 2*math.Pi)
	return a + math.Max(-most, math.Min(most, d))
}
