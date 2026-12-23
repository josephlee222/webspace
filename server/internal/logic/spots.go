package logic

import (
	"math"
	"math/rand/v2"

	"github.com/josephlee222/webspace/server/internal/contract"
)

// Places a stand-in player walks to (internal/room, standins.go): the zones,
// what can be touched and what can be pressed, so one person can try a game
// for several.

// SpotKind is what a stand-in finds at a Spot.
type SpotKind uint8

// Spot kinds.
const (
	SpotZone  SpotKind = iota // stand in it for a while
	SpotTouch                 // walk through it
	SpotPress                 // press it (Interact with Name)
)

// Spot is somewhere to go.
type Spot struct {
	Kind SpotKind
	Name string
	Pos  [3]float64
}

// spotReach is how far from a zone's middle a stand-in goes at most: a zone
// as big as the space is not a place to go to.
const spotReach = 4.0

// Spots lists what there is to go to now: a coin somebody took is gone until
// it is back. Zones give a new point inside them each time.
func (e *Engine) Spots(rnd *rand.Rand) []Spot {
	var out []Spot
	for i := range e.p.zones {
		z := &e.p.zones[i]
		out = append(out, Spot{SpotZone, z.name, e.p.onFloor(z.inside(rnd))})
	}
	for i := range e.p.touch {
		d := &e.p.touch[i]
		items := e.sets[d.set]
		for k, pt := range d.points {
			if items[k].Model != "" {
				out = append(out, Spot{SpotTouch, d.set, e.p.onFloor(pt)})
			}
		}
	}
	for _, n := range sortedKeys(e.p.Public.Interactables) {
		it := e.p.Public.Interactables[n]
		r := it.Range
		if r == 0 {
			r = contract.DefaultInteractRange
		}
		// Beside it, not in it: a button stands where its spot is.
		a := rnd.Float64() * 2 * math.Pi
		off := min(1, r/2)
		out = append(out, Spot{SpotPress, n, e.p.onFloor([3]float64{it.At[0] + off*math.Sin(a), it.At[1], it.At[2] + off*math.Cos(a)})})
	}
	return out
}

// inside is a point on the floor of the zone, not at its very edge.
func (z *zoneDef) inside(rnd *rand.Rand) [3]float64 {
	rx, rz := (z.max[0]-z.min[0])/2, (z.max[2]-z.min[2])/2
	a, r := rnd.Float64()*2*math.Pi, 0.8*math.Sqrt(rnd.Float64())
	return [3]float64{z.min[0] + rx + math.Sin(a)*r*min(rx, spotReach), z.min[1],
		z.min[2] + rz + math.Cos(a)*r*min(rz, spotReach)}
}

// onFloor puts p at the height of the walkable floor nearest to it, when the
// space has a walking graph and the floor is about there.
func (p *Program) onFloor(at [3]float64) [3]float64 {
	if i := p.nav.Nearest(at); i >= 0 {
		if y := p.nav.Point(i)[1]; math.Abs(y-at[1]) < touchReachY {
			at[1] = y
		}
	}
	return at
}

// Route is the way from one point to another round what is in between: the
// points after `from`. Without a walking graph it is a straight line.
func (e *Engine) Route(from, to [3]float64) ([][3]float64, error) {
	r, err := e.p.nav.Route(from, to)
	if err != nil {
		return nil, err
	}
	return r[1:], nil
}
