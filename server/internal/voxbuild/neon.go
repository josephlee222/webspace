package voxbuild

import (
	"fmt"
	"math"
	"slices"
	"sort"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Neon glow: a glow colour may add neon settings (docs/voxel-spaces.md),
// which put it in the "neon" material, or "holo" for holograms, so the app
// swaps in its neon shader (WS_material). Each vertex carries TEXCOORD_1 =
// (strength, animation slot); the slot picks a row of the material's
// animation table, so animation costs no CPU work.
//
// Spill is baked here: an integer flood fill from the colour's cubes through
// air (solid cubes block it, see-through ones let it pass), falling off to
// nothing at the radius. The light reaching each cube face is sampled on a
// lattice lightCell apart and blended to each quad corner, written into
// TEXCOORD_1 of the voxel material as three 6-bit levels in two whole numbers
// under 4096 (exact after the app's 16-bit vertex compression); the app adds
// it as emission. Lit quads stay inside one lattice cell, so spill costs few
// extra triangles. Spill crosses layers that show at the same distances, so
// fine signs light coarse walls; props (which logic may move) neither give
// nor take it. Older apps draw neon as plain glow and ignore spill.

// Neon is one glow colour's checked settings.
type Neon struct {
	Strength float64
	Spill    *Spill
	Anim     *Anim
	Holo     bool
}

// Spill is the light a neon colour throws on nearby cubes.
type Spill struct{ Radius, Strength float64 }

// Anim is a neon colour's animation.
type Anim struct {
	Kind         string
	Speed, Phase float64
}

// Neon limits. Blink and flicker stay at 3 flashes a second or less
// (photosensitivity).
var (
	neonStrength      = [2]float64{0.2, 4.0}
	neonSpillRadius   = [2]float64{0.25, 8.0}
	neonSpillStrength = [2]float64{0.0, 4.0}
	neonAnimSpeed     = map[string][2]float64{"blink": {0.05, contract.MaxNeonFlash}, "pulse": {0.05, contract.MaxNeonSpeed},
		"scroll": {0.05, contract.MaxNeonSpeed}, "flicker": {0.05, contract.MaxNeonFlash}}
	neonKeys = []string{"strength", "spill", "anim", "holo"}
)

const (
	lightBits     = 6
	lightMax      = 1<<lightBits - 1
	lightStep     = float32(1.0 / 16.0)
	lightCell     = 1.0
	maxSpillSteps = 64
)

func pyG(f float64) string { return pyjson.ReprG(f) }

func neonNum(v any, lim [2]float64, where string) (float64, error) {
	f, ok := pyjson.Number(v)
	if !ok || !(lim[0] <= f && f <= lim[1]) {
		return 0, &Error{fmt.Sprintf("%s must be a number from %s to %s", where, pyG(lim[0]), pyG(lim[1]))}
	}
	return f, nil
}

// checkNeon is the settings with shorthands expanded.
func checkNeon(v any, where string) (*Neon, error) {
	s, ok := v.(*pyjson.Object)
	if !ok {
		return nil, &Error{where + " must be an object"}
	}
	var extra []string
	for _, k := range s.Keys() {
		if !slices.Contains(neonKeys, k) {
			extra = append(extra, k)
		}
	}
	if len(extra) > 0 {
		sort.Strings(extra)
		return nil, &Error{fmt.Sprintf("%s: neon takes %s, not %s", where, strings.Join(neonKeys, ", "),
			strings.Join(extra, ", "))}
	}
	out := &Neon{}
	var err error
	if out.Strength, err = neonNum(getOr(s, "strength", pyjson.Float(1)), neonStrength, where+".strength"); err != nil {
		return nil, err
	}
	if sp, ok := s.Get("spill"); ok {
		o, isObj := sp.(*pyjson.Object)
		if !isObj {
			o = pyjson.NewObject("radius", sp)
		}
		for _, k := range o.Keys() {
			if k != "radius" && k != "strength" {
				return nil, &Error{where + ".spill takes radius and strength"}
			}
		}
		out.Spill = &Spill{}
		rv, _ := o.Get("radius")
		if out.Spill.Radius, err = neonNum(rv, neonSpillRadius, where+".spill.radius"); err != nil {
			return nil, err
		}
		if out.Spill.Strength, err = neonNum(getOr(o, "strength", pyjson.Float(1)), neonSpillStrength,
			where+".spill.strength"); err != nil {
			return nil, err
		}
	}
	if an, ok := s.Get("anim"); ok {
		o, isObj := an.(*pyjson.Object)
		if !isObj {
			o = pyjson.NewObject("kind", an)
		}
		for _, k := range o.Keys() {
			if k != "kind" && k != "speed" && k != "phase" {
				return nil, &Error{where + ".anim takes kind, speed and phase"}
			}
		}
		kv, _ := o.Get("kind")
		kind, _ := kv.(string)
		if !slices.Contains(contract.NeonAnims, kind) {
			return nil, &Error{fmt.Sprintf("%s.anim.kind must be one of %s", where, strings.Join(contract.NeonAnims, ", "))}
		}
		out.Anim = &Anim{Kind: kind}
		if out.Anim.Speed, err = neonNum(getOr(o, "speed", pyjson.Float(1)), neonAnimSpeed[kind],
			where+".anim.speed"); err != nil {
			return nil, err
		}
		if out.Anim.Phase, err = neonNum(getOr(o, "phase", pyjson.Float(0)), [2]float64{0, 1},
			where+".anim.phase"); err != nil {
			return nil, err
		}
	}
	if h, ok := s.Get("holo"); ok {
		b, isBool := h.(bool)
		if !isBool {
			return nil, &Error{where + ".holo must be true or false"}
		}
		out.Holo = b
	}
	return out, nil
}

func getOr(o *pyjson.Object, key string, def any) any {
	if v, ok := o.Get(key); ok {
		return v
	}
	return def
}

// animTable is the animation rows of one file's neon
// materials, in the order they are first met; slot 0 is still.
type animTable struct{ rows []Anim }

func (t *animTable) slot(n *Neon) (int, error) {
	if n.Anim == nil {
		return 0, nil
	}
	for i, a := range t.rows {
		if a == *n.Anim {
			return i + 1, nil
		}
	}
	if len(t.rows) >= contract.MaxNeonAnims {
		return 0, &Error{fmt.Sprintf("a space may use at most %d different neon animations", contract.MaxNeonAnims)}
	}
	t.rows = append(t.rows, *n.Anim)
	return len(t.rows), nil
}

// spillSource is one neon colour's spill for other layers.
type spillSource struct {
	hex              string
	radius, strength float64
	at               [][3]float64 // cube centres, metres
}

// neonSources is a grid's spill for other layers.
func neonSources(g *Grid) []spillSource {
	var out []spillSource
	for _, i := range sortedNeon(g.Pal) {
		sp := g.Pal.Neon[i].Spill
		if sp == nil || sp.Strength <= 0 {
			continue
		}
		var at [][3]float64
		g.each(func(x, y, z int, c uint8) {
			if int(c) == i {
				var p [3]float64
				for k, v := range [3]int{x, y, z} {
					p[k] = g.Lo[k] + float64((float64(v)+0.5)*g.Voxel)
				}
				at = append(at, p)
			}
		})
		if len(at) > 0 {
			out = append(out, spillSource{g.Pal.Hex[i], sp.Radius, sp.Strength, at})
		}
	}
	return out
}

func sortedNeon(p *Palette) []int {
	keys := make([]int, 0, len(p.Neon))
	for i := range p.Neon {
		keys = append(keys, i)
	}
	sort.Ints(keys)
	return keys
}

// each calls fn for every filled cube in x, y, z order.
func (g *Grid) each(fn func(x, y, z int, c uint8)) {
	i := 0
	for x := range g.Shape[0] {
		for y := range g.Shape[1] {
			for z := range g.Shape[2] {
				if c := g.V[i]; c != Air {
					fn(x, y, z, c)
				}
				i++
			}
		}
	}
}

// lightField is baked spill levels (0..63 a channel) in
// the box of cubes from lo with size size; zero outside.
type lightField struct {
	lo, size [3]int
	levels   []uint8 // ((x*sy + y)*sz + z)*3 + channel
}

func (f *lightField) at(p [3]int) (out [3]int32, ok bool) {
	var r [3]int
	for k := range 3 {
		r[k] = p[k] - f.lo[k]
		if r[k] < 0 || r[k] >= f.size[k] {
			return out, false
		}
	}
	i := ((r[0]*f.size[1]+r[1])*f.size[2] + r[2]) * 3
	return [3]int32{int32(f.levels[i]), int32(f.levels[i+1]), int32(f.levels[i+2])}, true
}

type spillGroup struct {
	hex      string
	steps    int
	strength float64
	own      []int
	cells    [][3]int
}

// bake is the spill light reaching a grid, or nil when none
// does. passable: cubes light passes through.
func bake(g *Grid, passable []bool, extra []spillSource) *lightField {
	shape := g.Shape
	var groups []*spillGroup
	group := func(hex string, radius, strength float64) *spillGroup {
		steps := max(1, min(maxSpillSteps, pyjson.RoundHalfEven(radius/g.Voxel)))
		for _, gr := range groups {
			if gr.hex == hex && gr.steps == steps && gr.strength == strength {
				return gr
			}
		}
		gr := &spillGroup{hex: hex, steps: steps, strength: strength}
		groups = append(groups, gr)
		return gr
	}
	for _, i := range sortedNeon(g.Pal) {
		if sp := g.Pal.Neon[i].Spill; sp != nil && sp.Strength > 0 {
			gr := group(g.Pal.Hex[i], sp.Radius, sp.Strength)
			gr.own = append(gr.own, i)
		}
	}
	for _, src := range extra {
		var cells [][3]int
		for _, p := range src.at {
			var c [3]int
			in := true
			for k := range 3 {
				c[k] = int(math.Floor((p[k] - g.Lo[k]) / g.Voxel))
				in = in && c[k] >= 0 && c[k] < shape[k]
			}
			if in {
				cells = append(cells, c)
			}
		}
		if len(cells) > 0 {
			gr := group(src.hex, src.radius, src.strength)
			gr.cells = append(gr.cells, cells...)
		}
	}
	type box struct {
		lo, hi [3]int
		gr     *spillGroup
		own    map[uint8]bool
		other  [][3]int
	}
	var boxes []box
	for _, gr := range groups {
		own := map[uint8]bool{}
		for _, i := range gr.own {
			own[uint8(i)] = true
		}
		var every [][3]int
		if len(own) > 0 {
			g.each(func(x, y, z int, c uint8) {
				if own[c] {
					every = append(every, [3]int{x, y, z})
				}
			})
		}
		other := uniqueRows(gr.cells)
		every = append(every, other...)
		if len(every) == 0 {
			continue
		}
		lo, hi := every[0], every[0]
		for _, c := range every {
			for k := range 3 {
				lo[k], hi[k] = min(lo[k], c[k]), max(hi[k], c[k])
			}
		}
		for k := range 3 {
			lo[k] = max(lo[k]-gr.steps, 0)
			hi[k] = min(hi[k]+gr.steps+1, shape[k])
		}
		boxes = append(boxes, box{lo, hi, gr, own, other})
	}
	if len(boxes) == 0 {
		return nil
	}
	ulo, uhi := boxes[0].lo, boxes[0].hi
	for _, b := range boxes {
		for k := range 3 {
			ulo[k], uhi[k] = min(ulo[k], b.lo[k]), max(uhi[k], b.hi[k])
		}
	}
	us := [3]int{uhi[0] - ulo[0], uhi[1] - ulo[1], uhi[2] - ulo[2]}
	light := make([]float32, us[0]*us[1]*us[2]*3)
	for _, b := range boxes {
		bs := [3]int{b.hi[0] - b.lo[0], b.hi[1] - b.lo[1], b.hi[2] - b.lo[2]}
		n := bs[0] * bs[1] * bs[2]
		bi := func(x, y, z int) int { return (x*bs[1]+y)*bs[2] + z }
		pas := make([]bool, n)
		src := make([]bool, n)
		start := make([]bool, n)
		for x := range bs[0] {
			for y := range bs[1] {
				for z := range bs[2] {
					gi := g.Index(x+b.lo[0], y+b.lo[1], z+b.lo[2])
					pas[bi(x, y, z)] = passable[gi]
					src[bi(x, y, z)] = b.own[g.V[gi]]
				}
			}
		}
		for _, o := range b.other {
			i := bi(o[0]-b.lo[0], o[1]-b.lo[1], o[2]-b.lo[2])
			if pas[i] {
				start[i] = true
			} else {
				src[i] = true // inside a cube here: light starts beside it
			}
		}
		steps := b.gr.steps
		level := make([]int, n)
		for x := range bs[0] {
			for y := range bs[1] {
				for z := range bs[2] {
					i := bi(x, y, z)
					if !pas[i] {
						continue
					}
					if start[i] {
						level[i] = steps
						continue
					}
					p := [3]int{x, y, z}
					for k := range 3 {
						for _, d := range [2]int{-1, 1} {
							q := p
							q[k] += d
							if q[k] >= 0 && q[k] < bs[k] && src[bi(q[0], q[1], q[2])] {
								level[i] = steps
							}
						}
					}
				}
			}
		}
		dilate(level, pas, bs, steps)
		lin, _ := SRGBToLinear(b.gr.hex)
		var rgb [3]float32
		for k := range 3 {
			rgb[k] = float32(float32(lin[k]) * float32(b.gr.strength))
		}
		fsteps := float32(steps)
		for x := range bs[0] {
			for y := range bs[1] {
				for z := range bs[2] {
					lv := level[bi(x, y, z)]
					if lv == 0 {
						continue
					}
					f := float32(float32(lv) / fsteps)
					li := (((x+b.lo[0]-ulo[0])*us[1]+(y+b.lo[1]-ulo[1]))*us[2] + (z + b.lo[2] - ulo[2])) * 3
					for k := range 3 {
						light[li+k] = float32(light[li+k] + float32(f*rgb[k]))
					}
				}
			}
		}
	}
	levels := make([]uint8, len(light))
	for i, l := range light {
		v := math.RoundToEven(float64(float32(l / lightStep)))
		levels[i] = uint8(max(0, min(lightMax, v)))
	}
	return &lightField{lo: ulo, size: us, levels: levels}
}

// dilate spreads each cube's level to its 6 neighbours, one less a step,
// only through passable cubes (a breadth-first fill gives
// the same levels as its rounds).
func dilate(level []int, pas []bool, s [3]int, steps int) {
	queue := make([]int, 0, 64)
	for i, v := range level {
		if v > 0 {
			queue = append(queue, i)
		}
	}
	for head := 0; head < len(queue); head++ {
		i := queue[head]
		v := level[i] - 1
		if v <= 0 {
			continue
		}
		x, y, z := i/(s[1]*s[2]), (i/s[2])%s[1], i%s[2]
		p := [3]int{x, y, z}
		for k := range 3 {
			for _, d := range [2]int{-1, 1} {
				q := p
				q[k] += d
				if q[k] < 0 || q[k] >= s[k] {
					continue
				}
				j := (q[0]*s[1]+q[1])*s[2] + q[2]
				if pas[j] && level[j] < v {
					level[j] = v
					queue = append(queue, j)
				}
			}
		}
	}
	_ = steps
}

// uniqueRows is the rows sorted, without repeats.
func uniqueRows(rows [][3]int) [][3]int {
	if len(rows) == 0 {
		return nil
	}
	out := slices.Clone(rows)
	slices.SortFunc(out, func(a, b [3]int) int {
		for k := range 3 {
			if a[k] != b[k] {
				return a[k] - b[k]
			}
		}
		return 0
	})
	return slices.Compact(out)
}
