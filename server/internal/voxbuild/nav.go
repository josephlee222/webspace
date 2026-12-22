package voxbuild

import (
	"fmt"
	"math"
	"slices"
	"strings"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Nav graphs for NPCs from a scene's colliders ("nav": "auto", logic/nav.json,
// docs/npcs.md):
//
//  1. A grid of columns (navCell, coarser on very large spaces) lists, for
//     each column, the solid spans of every collider over it (its box around
//     it, turned ones included), and the same spans widened by the walker's
//     radius.
//  2. The top of each solid span is a floor where a walker fits: nothing of
//     the widened spans in the navHeadroom above it, apart from what is low
//     enough to step onto.
//  3. Floors next to each other join when the step between them is at most
//     navStep, an avatar's step (a diagonal also needs both of its sides).
//     Tiny islands (wall tops, a crate) are dropped.
//  4. The kept points are the cells beside obstacle corners (where shortest
//     ways bend) and a sparse lattice (for snapping and wandering), at most
//     navMaxPoints. Points join when the straight line between them crosses
//     only joined floor; a part of the floor whose points did not all join
//     gets the way between them added.

// NavFile is where the nav graph goes in a space folder.
const NavFile = "logic/nav.json"

const (
	navCell        = 0.25
	navMaxColumns  = 160_000
	navMaxPoints   = 960 // under contract.MaxNavPoints
	navRadius      = 0.3
	navHeadroom    = 1.8
	navStep        = 0.35
	navLattice     = 4.0
	navMaxLinksPer = 8
	navMinArea     = 2.0
	navCornerGap   = 1.0
	navStartReach  = 2.0
)

// navStepTol is navStep + 1e-6 added in float64 (Go would fold the constants
// exactly, which gives another last bit).
var navStepTol = func() float64 { s, e := navStep, 1e-6; return s + e }()

var navDirs = [8][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}, {1, 1}, {1, -1}, {-1, 1}, {-1, -1}}

// navRot is p turned by yaw degrees about +Y.
func navRot(p [3]float64, yaw float64) [3]float64 {
	a := radians(yaw)
	c, s := math.Cos(a), math.Sin(a)
	return [3]float64{float64(p[0]*c) + float64(p[2]*s), p[1], float64(-p[0]*s) + float64(p[2]*c)}
}

// colliderBox is the world box round a collider.
func (s *Scene) colliderBox(c *collider) (lo, hi [3]float64) {
	t := [3]float64{num(c.t[0]), num(c.t[1]), num(c.t[2])}
	yaw := 0.0
	if c.yaw != nil {
		yaw = num(c.yaw)
	}
	var corners [][3]float64
	switch get(c.shape, "type") {
	case "box":
		size := get(get(c.shape, "box").(*pyjson.Object), "size").([]any)
		h := [3]float64{num(size[0]) / 2, num(size[1]) / 2, num(size[2]) / 2}
		for _, sx := range []float64{-1, 1} {
			for _, sy := range []float64{-1, 1} {
				for _, sz := range []float64{-1, 1} {
					corners = append(corners, [3]float64{sx * h[0], sy * h[1], sz * h[2]})
				}
			}
		}
	case "cylinder":
		cy := get(c.shape, "cylinder").(*pyjson.Object)
		rr, hh := num(get(cy, "radius")), float64(num(get(cy, "height"))/2)
		return [3]float64{t[0] - rr, t[1] - hh, t[2] - rr}, [3]float64{t[0] + rr, t[1] + hh, t[2] + rr}
	case "sphere":
		rr := num(get(get(c.shape, "sphere").(*pyjson.Object), "radius"))
		return [3]float64{t[0] - rr, t[1] - rr, t[2] - rr}, [3]float64{t[0] + rr, t[1] + rr, t[2] + rr}
	default:
		for _, p := range s.hulls[int(get(c.shape, "hull").(pyjson.Int))].pts {
			corners = append(corners, [3]float64{num(p[0]), num(p[1]), num(p[2])})
		}
	}
	if yaw != 0 {
		for i, p := range corners {
			corners[i] = navRot(p, yaw)
		}
	}
	for k := 0; k < 3; k++ {
		mn, mx := math.Inf(1), math.Inf(-1)
		for _, p := range corners {
			mn, mx = min(mn, p[k]), max(mx, p[k])
		}
		lo[k], hi[k] = t[k]+mn, t[k]+mx
	}
	return lo, hi
}

type navLevel struct {
	y  float64
	id int
}

type navCellPos struct {
	i, k int
	y    float64
}

// navFloor is walkable cells by column and level.
type navFloor struct {
	x0, z0, cell float64
	nx, nz       int
	levels       map[[2]int][]navLevel
	cells        []navCellPos
	adj          [][]int
	joined       []map[[2]int]bool
}

func (f *navFloor) add(i, k int, y float64) {
	key := [2]int{i, k}
	f.levels[key] = append(f.levels[key], navLevel{y, len(f.cells)})
	f.cells = append(f.cells, navCellPos{i, k, y})
	f.adj = append(f.adj, nil)
	f.joined = append(f.joined, nil)
}

// at is the cell of column (i, k) a step away from height y, or -1.
func (f *navFloor) at(i, k int, y float64) int {
	levels := f.levels[[2]int{i, k}]
	if len(levels) == 0 {
		return -1
	}
	if len(levels) == 1 {
		if math.Abs(levels[0].y-y) <= navStepTol {
			return levels[0].id
		}
		return -1
	}
	best, gap := -1, navStepTol
	for _, l := range levels {
		if d := math.Abs(l.y - y); d <= gap {
			best, gap = l.id, d
		}
	}
	return best
}

func (f *navFloor) pos(cid int) []any {
	c := f.cells[cid]
	return []any{
		pyjson.Float(pyjson.Round(f.x0+float64((float64(c.i)+0.5)*f.cell), 2)),
		pyjson.Float(pyjson.Round(c.y, 2)),
		pyjson.Float(pyjson.Round(f.z0+float64((float64(c.k)+0.5)*f.cell), 2)),
	}
}

func pyCeil(x float64) int  { return int(math.Ceil(x)) }
func pyFloor(x float64) int { return int(math.Floor(x)) }

func (s *Scene) navFloors() *navFloor {
	if len(s.colliders) == 0 {
		return nil
	}
	type box struct{ lo, hi [3]float64 }
	boxes := make([]box, len(s.colliders))
	x0, z0, x1, z1 := math.Inf(1), math.Inf(1), math.Inf(-1), math.Inf(-1)
	for i, c := range s.colliders {
		lo, hi := s.colliderBox(c)
		boxes[i] = box{lo, hi}
		x0, z0 = min(x0, lo[0]), min(z0, lo[2])
		x1, z1 = max(x1, hi[0]), max(z1, hi[2])
	}
	cell := navCell
	for pyCeil((x1-x0)/cell)*pyCeil((z1-z0)/cell) > navMaxColumns {
		cell *= 2
	}
	nx, nz := max(1, pyCeil((x1-x0)/cell)), max(1, pyCeil((z1-z0)/cell))
	type span struct{ a, b float64 }
	solid := map[[2]int][]span{}
	wide := map[[2]int][]span{}
	cols := func(a, b, origin float64, n int) (int, int) {
		return max(0, pyCeil((a-origin)/cell-0.5)), min(n-1, pyFloor((b-origin)/cell-0.5))
	}
	for _, b := range boxes {
		i0, i1 := cols(b.lo[0], b.hi[0], x0, nx)
		k0, k1 := cols(b.lo[2], b.hi[2], z0, nz)
		for i := i0; i <= i1; i++ {
			for k := k0; k <= k1; k++ {
				solid[[2]int{i, k}] = append(solid[[2]int{i, k}], span{b.lo[1], b.hi[1]})
			}
		}
		i0, i1 = cols(b.lo[0]-navRadius, b.hi[0]+navRadius, x0, nx)
		k0, k1 = cols(b.lo[2]-navRadius, b.hi[2]+navRadius, z0, nz)
		for i := i0; i <= i1; i++ {
			for k := k0; k <= k1; k++ {
				wide[[2]int{i, k}] = append(wide[[2]int{i, k}], span{b.lo[1], b.hi[1]})
			}
		}
	}
	f := &navFloor{x0: x0, z0: z0, cell: cell, nx: nx, nz: nz, levels: map[[2]int][]navLevel{}}
	keys := make([][2]int, 0, len(solid))
	for k := range solid {
		keys = append(keys, k)
	}
	slices.SortFunc(keys, func(a, b [2]int) int {
		if a[0] != b[0] {
			return a[0] - b[0]
		}
		return a[1] - b[1]
	})
	for _, key := range keys {
		spans := slices.Clone(solid[key])
		slices.SortFunc(spans, func(p, q span) int {
			switch {
			case p.a < q.a:
				return -1
			case p.a > q.a:
				return 1
			case p.b < q.b:
				return -1
			case p.b > q.b:
				return 1
			}
			return 0
		})
		var tops []float64
		cur := spans[0]
		for _, sp := range spans[1:] {
			if sp.a <= cur.b+1e-6 {
				cur.b = max(cur.b, sp.b)
			} else {
				tops = append(tops, cur.b)
				cur = sp
			}
		}
		tops = append(tops, cur.b)
		blocks := wide[key]
		for _, y := range tops {
			blocked := false
			for _, bl := range blocks {
				if bl.a < y+navHeadroom && bl.b > y+navStep {
					blocked = true
					break
				}
			}
			if !blocked {
				f.add(key[0], key[1], y)
			}
		}
	}
	return f
}

func (f *navFloor) join() {
	for cid, c := range f.cells {
		var side [4]int
		var adj []int
		for d := 0; d < 4; d++ {
			side[d] = f.at(c.i+navDirs[d][0], c.k+navDirs[d][1], c.y)
			if side[d] >= 0 {
				adj = append(adj, side[d])
			}
		}
		sideOf := func(di, dk int) int {
			for d := 0; d < 4; d++ {
				if navDirs[d] == [2]int{di, dk} {
					return side[d]
				}
			}
			return -1
		}
		for _, d := range navDirs[4:] {
			if sideOf(d[0], 0) >= 0 && sideOf(0, d[1]) >= 0 {
				if n := f.at(c.i+d[0], c.k+d[1], c.y); n >= 0 {
					adj = append(adj, n)
				}
			}
		}
		f.adj[cid] = adj
	}
	for cid := range f.cells { // both ways only (a step down may not be a step up)
		var kept []int
		for _, n := range f.adj[cid] {
			if slices.Contains(f.adj[n], cid) {
				kept = append(kept, n)
			}
		}
		f.adj[cid] = kept
		c := f.cells[cid]
		j := map[[2]int]bool{}
		for _, n := range kept {
			j[[2]int{f.cells[n].i - c.i, f.cells[n].k - c.k}] = true
		}
		f.joined[cid] = j
	}
}

func (f *navFloor) components() []int {
	comp := make([]int, len(f.cells))
	for i := range comp {
		comp[i] = -1
	}
	count := 0
	for start := range f.cells {
		if comp[start] >= 0 {
			continue
		}
		comp[start] = count
		todo := []int{start}
		for len(todo) > 0 {
			c := todo[len(todo)-1]
			todo = todo[:len(todo)-1]
			for _, n := range f.adj[c] {
				if comp[n] < 0 {
					comp[n] = count
					todo = append(todo, n)
				}
			}
		}
		count++
	}
	return comp
}

// sees walks the cells under the line a-b: every step joined floor.
func (f *navFloor) sees(a, b int) bool {
	ca, cb := f.cells[a], f.cells[b]
	steps := max(absInt(cb.i-ca.i), absInt(cb.k-ca.k)) * 2
	cur := a
	for s := 1; s <= steps; s++ {
		fr := float64(s) / float64(steps)
		i := pyFloor(float64(ca.i) + float64(float64(cb.i-ca.i)*fr) + 0.5)
		k := pyFloor(float64(ca.k) + float64(float64(cb.k-ca.k)*fr) + 0.5)
		cc := f.cells[cur]
		if i == cc.i && k == cc.k {
			continue
		}
		nxt := f.at(i, k, cc.y)
		if nxt < 0 || !slices.Contains(f.adj[cur], nxt) {
			return false
		}
		cur = nxt
	}
	return cur == b
}

func absInt(v int) int {
	if v < 0 {
		return -v
	}
	return v
}

// gridDist is math.hypot of whole cell steps: the sum of squares is exact,
// so its correctly rounded square root is the exact distance's nearest float.
func gridDist(di, dk int) float64 { return math.Sqrt(float64(di*di + dk*dk)) }

func (f *navFloor) pick(comp []int, keep map[int]bool, lattice float64) []int {
	cells := f.cells
	var corners []int
	for cid, joined := range f.joined {
		if !keep[comp[cid]] || len(joined) == 8 {
			continue
		}
		for _, d := range navDirs[4:] {
			if !joined[d] && joined[[2]int{d[0], 0}] && joined[[2]int{0, d[1]}] {
				corners = append(corners, cid) // an obstacle's corner: ways bend here
				break
			}
		}
	}
	step := max(1, pyjson.RoundHalfEven(lattice/f.cell))
	var grid []int
	for cid, c := range cells {
		if keep[comp[cid]] && c.i%step == step/2 && c.k%step == step/2 {
			grid = append(grid, cid)
		}
	}
	var chosen []int
	taken := map[[2]int][]int{}
	gap := max(1, pyjson.RoundHalfEven(navCornerGap/f.cell))
	nearTaken := func(cid int) bool {
		c := cells[cid]
		for di := -1; di <= 1; di++ {
			for dk := -1; dk <= 1; dk++ {
				for _, o := range taken[[2]int{c.i/gap + di, c.k/gap + dk}] {
					oc := cells[o]
					if max(absInt(oc.i-c.i), absInt(oc.k-c.k)) < gap && math.Abs(oc.y-c.y) <= navStep {
						return true
					}
				}
			}
		}
		return false
	}
	for _, cid := range append(corners, grid...) {
		if !nearTaken(cid) {
			c := cells[cid]
			key := [2]int{c.i / gap, c.k / gap}
			taken[key] = append(taken[key], cid)
			chosen = append(chosen, cid)
		}
	}
	have := map[int]bool{}
	for _, c := range chosen {
		have[comp[c]] = true
	}
	var missing []int
	for c := range keep {
		if !have[c] {
			missing = append(missing, c)
		}
	}
	slices.Sort(missing)
	for _, c := range missing { // every kept island gets a point
		var members []int
		for cid := range cells {
			if comp[cid] == c {
				members = append(members, cid)
			}
		}
		chosen = append(chosen, members[len(members)/2])
	}
	return chosen
}

func (f *navFloor) link(comp, pts []int, reach float64) [][2]int {
	cells := f.cells
	bucket := max(1, pyCeil(reach/f.cell))
	buckets := map[[2]int][]int{}
	for n, cid := range pts {
		c := cells[cid]
		key := [2]int{c.i / bucket, c.k / bucket}
		buckets[key] = append(buckets[key], n)
	}
	links := map[[2]int]bool{}
	type near struct {
		d float64
		m int
	}
	for n, cid := range pts {
		c := cells[cid]
		var ns []near
		for di := -1; di <= 1; di++ {
			for dk := -1; dk <= 1; dk++ {
				for _, m := range buckets[[2]int{c.i/bucket + di, c.k/bucket + dk}] {
					if m == n || comp[pts[m]] != comp[cid] {
						continue
					}
					mc := cells[pts[m]]
					if d := gridDist(mc.i-c.i, mc.k-c.k) * f.cell; d <= reach {
						ns = append(ns, near{d, m})
					}
				}
			}
		}
		slices.SortFunc(ns, func(a, b near) int {
			switch {
			case a.d < b.d:
				return -1
			case a.d > b.d:
				return 1
			}
			return a.m - b.m
		})
		made := 0
		for _, nb := range ns {
			if made >= navMaxLinksPer {
				break
			}
			pair := [2]int{min(n, nb.m), max(n, nb.m)}
			if links[pair] {
				made++
				continue
			}
			if f.sees(cid, pts[nb.m]) {
				links[pair] = true
				made++
			}
		}
	}
	return sortedPairs(links)
}

func sortedPairs(set map[[2]int]bool) [][2]int {
	out := make([][2]int, 0, len(set))
	for p := range set {
		out = append(out, p)
	}
	slices.SortFunc(out, func(a, b [2]int) int {
		if a[0] != b[0] {
			return a[0] - b[0]
		}
		return a[1] - b[1]
	})
	return out
}

// bridge joins the points of one floor part that the straight links left
// in separate groups.
func (f *navFloor) bridge(comp, pts []int, links [][2]int) ([]int, [][2]int) {
	pts = slices.Clone(pts)
	set := map[[2]int]bool{}
	for _, l := range links {
		set[l] = true
	}
	for {
		parent := make([]int, len(pts))
		for i := range parent {
			parent[i] = i
		}
		find := func(a int) int {
			for parent[a] != a {
				parent[a] = parent[parent[a]]
				a = parent[a]
			}
			return a
		}
		for _, l := range sortedPairs(set) {
			parent[find(l[0])] = find(l[1])
		}
		index := map[int]int{}
		for n, cid := range pts {
			index[cid] = n
		}
		type gkey struct{ comp, root int }
		groups := map[gkey][]int{}
		var gkeys []gkey
		for n, cid := range pts {
			k := gkey{comp[cid], find(n)}
			if _, ok := groups[k]; !ok {
				gkeys = append(gkeys, k)
			}
			groups[k] = append(groups[k], n)
		}
		slices.SortFunc(gkeys, func(a, b gkey) int {
			if a.comp != b.comp {
				return a.comp - b.comp
			}
			return a.root - b.root
		})
		var split [][]int
		for i := 0; i < len(gkeys); {
			j := i
			for j < len(gkeys) && gkeys[j].comp == gkeys[i].comp {
				j++
			}
			if j-i > 1 {
				split = [][]int{groups[gkeys[i]]}
				break
			}
			i = j
		}
		if split == nil {
			return pts, sortedPairs(set)
		}
		start := map[int]bool{}
		var starts []int
		for _, n := range split[0] {
			if !start[pts[n]] {
				start[pts[n]] = true
				starts = append(starts, pts[n])
			}
		}
		slices.Sort(starts)
		came := map[int]int{}
		for _, c := range starts {
			came[c] = -1
		}
		todo := starts
		end := -1
		for len(todo) > 0 {
			c := todo[0]
			todo = todo[1:]
			if _, ok := index[c]; ok && !start[c] {
				end = c
				break
			}
			for _, nb := range f.adj[c] {
				if _, seen := came[nb]; !seen {
					came[nb] = c
					todo = append(todo, nb)
				}
			}
		}
		if end < 0 { // cannot happen: the groups share a floor part
			return pts, sortedPairs(set)
		}
		path := []int{end}
		for came[path[len(path)-1]] >= 0 {
			path = append(path, came[path[len(path)-1]])
		}
		slices.Reverse(path) // from a point of the first group to another point
		for at := 0; at < len(path)-1; {
			far := at + 1
			for j := len(path) - 1; j > at; j-- {
				if f.sees(path[at], path[j]) {
					far = j
					break
				}
			}
			a, b := path[at], path[far]
			for _, cid := range []int{a, b} {
				if _, ok := index[cid]; !ok {
					index[cid] = len(pts)
					pts = append(pts, cid)
				}
			}
			set[[2]int{min(index[a], index[b]), max(index[a], index[b])}] = true
			at = far
		}
	}
}

// startParts is the floor parts under the starts.
func (f *navFloor) startParts(comp []int, starts [][3]float64) map[int]bool {
	parts := map[int]bool{}
	reach := max(1, pyCeil(navStartReach/f.cell))
	for _, p := range starts {
		ci := pyFloor((p[0] - f.x0) / f.cell)
		ck := pyFloor((p[2] - f.z0) / f.cell)
		best, bd := -1, math.Inf(1)
		for di := -reach; di <= reach; di++ {
			for dk := -reach; dk <= reach; dk++ {
				for _, l := range f.levels[[2]int{ci + di, ck + dk}] {
					if d := gridDist(di, dk); math.Abs(l.y-p[1]) <= 1.0 && d < bd {
						best, bd = l.id, d
					}
				}
			}
		}
		if best >= 0 {
			parts[comp[best]] = true
		}
	}
	return parts
}

// NavGraph is a nav graph: points in metres and links by point index.
type NavGraph struct {
	Points [][]any // [x, y, z]: Floats (generated) or as written
	Links  [][]any // [a, b]
}

// navGenerate is the nav graph of the scene's colliders, with starts
// (spawns, NPCs) choosing the floor parts that get points.
func (s *Scene) navGenerate(starts [][3]float64) (*NavGraph, error) {
	f := s.navFloors()
	if f == nil {
		return &NavGraph{}, nil
	}
	f.join()
	comp := f.components()
	sizes := map[int]int{}
	for _, c := range comp {
		sizes[c]++
	}
	keep := map[int]bool{}
	for c, n := range sizes {
		if float64(n)*f.cell*f.cell >= navMinArea {
			keep[c] = true
		}
	}
	if len(starts) > 0 {
		if parts := f.startParts(comp, starts); len(parts) > 0 {
			keep = parts
		}
	}
	lattice := navLattice
	var pts []int
	for {
		pts = f.pick(comp, keep, lattice)
		if float64(len(pts)) <= navMaxPoints*0.8 || lattice > 64 {
			break
		}
		lattice *= 1.5
	}
	links := f.link(comp, pts, max(lattice*1.6, 6.0))
	pts, links = f.bridge(comp, pts, links)
	if len(pts) > navMaxPoints {
		return nil, errf("nav auto: %d points, more than %d (split the space or give nav by hand)", len(pts), navMaxPoints)
	}
	g := &NavGraph{}
	for _, c := range pts {
		g.Points = append(g.Points, f.pos(c))
	}
	for _, l := range links {
		g.Links = append(g.Links, []any{pyjson.Int(l[0]), pyjson.Int(l[1])})
	}
	return g, nil
}

// Text is logic/nav.json with one point, or a row of eight
// links, per line.
func (g *NavGraph) Text() []byte {
	pts := make([]string, len(g.Points))
	for i, p := range g.Points {
		pts[i] = string(pyjson.Dumps(p))
	}
	var rows []string
	for i := 0; i < len(g.Links); i += 8 {
		row := g.Links[i:min(i+8, len(g.Links))]
		parts := make([]string, len(row))
		for j, l := range row {
			parts[j] = string(pyjson.Dumps(l))
		}
		rows = append(rows, strings.Join(parts, ", "))
	}
	return fmt.Appendf(nil, "{\n  \"points\": [\n    %s\n  ],\n  \"links\": [\n    %s\n  ]\n}\n",
		strings.Join(pts, ",\n    "), strings.Join(rows, ",\n    "))
}

// navGiven reads a hand-made graph from voxspace.json (checked by Check).
func navGiven(v *pyjson.Object) *NavGraph {
	g := &NavGraph{}
	for _, p := range get(v, "points").([]any) {
		g.Points = append(g.Points, p.([]any))
	}
	for _, l := range get(v, "links").([]any) {
		g.Links = append(g.Links, l.([]any))
	}
	return g
}
