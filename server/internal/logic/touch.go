package logic

import (
	"slices"

	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// Things visitors walk into: round zones, and prop sets whose items fire
// touch when someone reaches one (a coin, a heart, a key).

// touchReachY is how far above or below an item still counts as touching it:
// positions are at the feet, and an item may float at chest height.
const touchReachY = 2.0

// touchDef is a set with touch, its items' points worked out once.
type touchDef struct {
	set    string
	r2     float64
	points [][3]float64
}

// touched is an item a player is within reach of.
type touched struct {
	set  string
	item int
}

func (p *Program) compileTouch() {
	for _, n := range sortedKeys(p.Public.Sets) {
		if s := p.Public.Sets[n]; s.Touch > 0 {
			p.touch = append(p.touch, touchDef{set: n, r2: s.Touch * s.Touch, points: s.Points()})
		}
	}
}

// holds: p is inside the box, or inside the upright cylinder that fills it.
func (z *zoneDef) holds(p [3]float64) bool {
	if !inBox(p, z.min, z.max) {
		return false
	}
	if !z.round {
		return true
	}
	rx, rz := (z.max[0]-z.min[0])/2, (z.max[2]-z.min[2])/2
	x, y := (p[0]-z.min[0]-rx)/rx, (p[2]-z.min[2]-rz)/rz
	return x*x+y*y <= 1
}

// updateTouch fires touch for each showing item pl has just come within
// reach of. One that somebody took a moment ago shows nothing any more and
// fires nothing.
func (e *Engine) updateTouch(pl *player) {
	if len(e.p.touch) == 0 || !pl.hasPos {
		return
	}
	var now []touched
	for i := range e.p.touch {
		d := &e.p.touch[i]
		items := e.sets[d.set]
		for k, pt := range d.points {
			dx, dy, dz := pl.pos[0]-pt[0], pl.pos[1]-pt[1], pl.pos[2]-pt[2]
			if dx*dx+dz*dz <= d.r2 && dy >= -touchReachY && dy <= touchReachY && items[k].Model != "" {
				now = append(now, touched{d.set, k})
			}
		}
	}
	before := pl.touching
	pl.touching = now
	for _, t := range now {
		if !slices.Contains(before, t) && e.sets[t.set][t.item].Model != "" && e.paused == "" {
			e.fire(event{kind: "touch", target: t.set, item: t.item + 1, who: pl.id})
		}
	}
}

// untouch: item i of a set shows something else now, so whoever stands at it
// may touch it anew.
func (e *Engine) untouch(set string, i int) {
	if e.p.Public.Sets[set].Touch == 0 {
		return
	}
	for _, pl := range e.players {
		if k := slices.Index(pl.touching, touched{set, i}); k >= 0 {
			pl.touching = slices.Delete(pl.touching, k, k+1)
		}
		pl.moved = true
	}
}

// zoneIndex finds a zone by name, -1 without one.
func (e *Engine) zoneIndex(name string) int {
	return slices.IndexFunc(e.p.zones, func(z zoneDef) bool { return z.name == name })
}

// addValue adds v to out unless it is there already or stands for nobody.
func addValue(out []expr.Value, v expr.Value) []expr.Value {
	if n, ok := v.Num(); ok && n == 0 {
		return out
	}
	if t, ok := v.Text(); ok && t == "" {
		return out
	}
	if b, ok := v.Bool(); (ok && !b) || v.IsNull() {
		return out
	}
	if slices.ContainsFunc(out, func(x expr.Value) bool { return expr.Equal(x, v) }) {
		return out
	}
	return append(out, v)
}
