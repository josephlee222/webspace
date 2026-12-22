package voxbuild

import (
	"fmt"
	"sort"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// The greedy mesher: a grid's visible cube faces merged into rectangles of
// one colour and one corner shading (a shaded strip beside a wall or a kerb
// is one rectangle too), cut into square chunks along X and Z (what is off
// screen is culled), one part per material kind (voxel, water,
// glow, and neon or holo for neon glow colours). Corner shading is baked into
// COLOR_0 with the palette colour, so a space needs one material and no light
// maps.
//
// TEXCOORD_1 carries what the app's shaders need:
//   - water: x is 1 at the corners of a surface that touch a solid cube at
//     the water's level (shore foam); its TEXCOORD_0 is the colour's flow in
//     metres a second;
//   - neon and holo: (strength, animation slot), neon.go;
//   - voxel, where neon spills light: the baked light at the corner.
//
// Older apps look at none of these and draw the same shapes.
//
// The quads' order and the vertex sharing are part of the output: a change
// here changes every space's bytes (testdata/*/expected).

// aoLevels is the corner brightness by how many of its 3 neighbours are
// solid.
var aoLevels = [4]float64{1.0, 0.8, 0.64, 0.52}

// grainSize is the voxel grain texture's side: one texel per cube.
const grainSize = 16

// defaultMaterials and neonMaterials are the looks of a source that sets
// none (neon and holo look like glow in older apps).
func defaultMaterials() *pyjson.Object {
	return pyjson.NewObject(
		"voxel", pyjson.NewObject("rough", pyjson.Float(0.92), "metal", pyjson.Float(0)),
		"water", pyjson.NewObject("rough", pyjson.Float(0.08), "metal", pyjson.Float(0), "alpha", pyjson.Float(0.72),
			"grain", false),
		"glow", pyjson.NewObject("rough", pyjson.Float(0.6), "metal", pyjson.Float(0),
			"emissive", []any{pyjson.Float(1), pyjson.Float(0.86), pyjson.Float(0.62)}))
}

func neonMaterials() *pyjson.Object {
	return pyjson.NewObject(
		"neon", pyjson.NewObject("rough", pyjson.Float(0.6), "metal", pyjson.Float(0),
			"emissive", []any{pyjson.Float(1), pyjson.Float(0.86), pyjson.Float(0.62)}),
		"holo", pyjson.NewObject("rough", pyjson.Float(0.4), "metal", pyjson.Float(0), "alpha", pyjson.Float(0.5),
			"grain", false, "emissive", []any{pyjson.Float(1), pyjson.Float(0.86), pyjson.Float(0.62)}))
}

// materialSettings is the given settings (or
// the defaults), neon and holo from neonMaterials where not given.
func materialSettings(materials *pyjson.Object) *pyjson.Object {
	out := neonMaterials()
	if materials.Len() == 0 {
		materials = defaultMaterials()
	}
	for _, k := range materials.Keys() {
		v, _ := materials.Get(k)
		out.Set(k, v)
	}
	return out
}

// voxMesh is indexed triangles for one material kind in one chunk.
type voxMesh struct {
	pos, nrm, col [][3]float64
	uv, uv2       [][2]float64
	idx           []uint32
	seen          map[vertKey]uint32
}

type vertKey struct {
	p, n, c [3]float64
	uv, uv2 [2]float64
	has2    bool
}

func (m *voxMesh) triangles() int { return len(m.idx) / 3 }

func (m *voxMesh) vert(p, n, c [3]float64, uv [2]float64, uv2 *[2]float64) uint32 {
	k := vertKey{p: p, n: n, c: c, uv: uv}
	if uv2 != nil {
		k.uv2, k.has2 = *uv2, true
	}
	if i, ok := m.seen[k]; ok {
		return i
	}
	i := uint32(len(m.pos))
	m.seen[k] = i
	m.pos = append(m.pos, p)
	m.nrm = append(m.nrm, n)
	m.col = append(m.col, c)
	m.uv = append(m.uv, uv)
	if uv2 != nil {
		m.uv2 = append(m.uv2, *uv2)
	}
	return i
}

// chunkKey is a chunk's place: (cx, cz).
type chunkKey [2]int

// chunkMesh is one chunk's parts by material kind.
type chunkMesh map[string]*voxMesh

// meshed is a grid's mesh by chunk.
type meshed map[chunkKey]chunkMesh

func (m meshed) sortedKeys() []chunkKey {
	keys := make([]chunkKey, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(i, j int) bool {
		if keys[i][0] != keys[j][0] {
			return keys[i][0] < keys[j][0]
		}
		return keys[i][1] < keys[j][1]
	})
	return keys
}

func (c chunkMesh) sortedKinds() []string {
	kinds := make([]string, 0, len(c))
	for k := range c {
		kinds = append(kinds, k)
	}
	sort.Strings(kinds)
	return kinds
}

// chunkTriangles counts each chunk's triangles.
func (m meshed) chunkTriangles() map[chunkKey]int {
	out := map[chunkKey]int{}
	for k, parts := range m {
		n := 0
		for _, vm := range parts {
			n += vm.triangles()
		}
		out[k] = n
	}
	return out
}

// mesher holds what meshGrid works out once per grid.
type mesher struct {
	g           *Grid
	kind        []string
	kindID      []int
	transparent []bool
	isWater     []bool
	isVoxel     []bool
	anyWater    bool
	opaque      []bool // per cube
	neonUV2     []*[2]float64
	linear      [][3]float64
	flow        [][2]float64
	field       *lightField
	nLight      int
	nChunk      int
	hideBottom  bool
	out         meshed
}

// meshGrid is the grid's visible faces, merged, per
// chunk and material kind. anims is the file's animation table; spill the
// neon sources of other layers that reach this one. hideBottom leaves out
// the faces looking down out of the lowest layer (the ground's underside).
func meshGrid(g *Grid, chunk float64, materials *pyjson.Object, anims *animTable, spill []spillSource,
	hideBottom bool) (meshed, error) {
	mats := materialSettings(materials)
	pal := g.Pal
	n := pal.Len()
	m := &mesher{g: g, kind: make([]string, n), kindID: make([]int, n), transparent: make([]bool, n),
		isWater: make([]bool, n), isVoxel: make([]bool, n), neonUV2: make([]*[2]float64, n),
		linear: make([][3]float64, n), flow: make([][2]float64, n), out: meshed{}, hideBottom: hideBottom}
	var kinds []string
	for i := 1; i < n; i++ {
		m.kind[i] = pal.Kind(i)
		if !contains(kinds, m.kind[i]) {
			kinds = append(kinds, m.kind[i])
		}
	}
	sort.Strings(kinds)
	for i := 1; i < n; i++ {
		m.kindID[i] = indexOf(kinds, m.kind[i]) + 1
		m.transparent[i] = m.kind[i] == "water" || m.kind[i] == "holo"
		m.isWater[i] = pal.Material[i] == "water"
		m.isVoxel[i] = m.kind[i] == "voxel"
		m.anyWater = m.anyWater || m.isWater[i]
		m.linear[i] = pal.Linear(i)
		if f, ok := pal.Flow[i]; ok {
			m.flow[i] = [2]float64{pyjson.RF(f[0]), pyjson.RF(f[1])}
		}
	}
	for _, k := range kinds {
		if !mats.Has(k) {
			return nil, &Error{fmt.Sprintf("palette uses material %s but no material settings are given for it",
				pyjson.ReprString(k))}
		}
	}
	m.opaque = make([]bool, len(g.V))
	passable := make([]bool, len(g.V))
	for i, c := range g.V {
		m.opaque[i] = c != Air && !m.transparent[c]
		passable[i] = !m.opaque[i]
	}
	if len(pal.Neon) > 0 {
		if anims == nil {
			anims = &animTable{}
		}
		for _, i := range sortedNeon(pal) {
			slot, err := anims.slot(pal.Neon[i])
			if err != nil {
				return nil, err
			}
			m.neonUV2[i] = &[2]float64{pyjson.RF(pal.Neon[i].Strength), float64(slot)}
		}
	}
	if len(pal.Neon) > 0 || len(spill) > 0 {
		if f := bake(g, passable, spill); f != nil {
			m.field = f
			m.nLight = max(1, pyjson.RoundHalfEven(lightCell/g.Voxel))
		}
	}
	m.nChunk = max(1, pyjson.RoundHalfEven(chunk/g.Voxel))
	for axis := range 3 {
		for _, sign := range [2]int{1, -1} {
			m.direction(axis, sign)
		}
	}
	return m.out, nil
}

func contains(s []string, v string) bool { return indexOf(s, v) >= 0 }

func indexOf(s []string, v string) int {
	for i, x := range s {
		if x == v {
			return i
		}
	}
	return -1
}

func (m *mesher) opaqueAt(p [3]int) bool {
	g := m.g
	for k := range 3 {
		if p[k] < 0 || p[k] >= g.Shape[k] {
			return false
		}
	}
	return m.opaque[g.Index(p[0], p[1], p[2])]
}

func b2i(b bool) int {
	if b {
		return 1
	}
	return 0
}

// quadCorners are a quad's corners as (b, c) offsets from (b0, c0).
var quadCorners = [4][2]int{{-1, -1}, {1, -1}, {1, 1}, {-1, 1}}

type run struct {
	c0, c1 int
	key    int64
	evenB  bool // may grow along b
}

type openKey struct {
	c0, c1 int
	key    int64
}

// openRuns is an insertion-ordered map of open rectangles to their first
// row, in the order they were set.
type openRuns struct {
	order []openKey
	first map[openKey]int
}

func newOpenRuns() *openRuns { return &openRuns{first: map[openKey]int{}} }

func (o *openRuns) set(k openKey, b int) {
	if _, ok := o.first[k]; !ok {
		o.order = append(o.order, k)
	}
	o.first[k] = b
}

func (o *openRuns) pop(k openKey, def int) int {
	b, ok := o.first[k]
	if !ok {
		return def
	}
	delete(o.first, k)
	for i, x := range o.order {
		if x == k {
			o.order = append(o.order[:i:i], o.order[i+1:]...)
			break
		}
	}
	return b
}

// direction meshes the faces looking along +axis (sign 1) or -axis.
func (m *mesher) direction(axis, sign int) {
	g := m.g
	bAx, cAx := (axis+1)%3, (axis+2)%3
	if bAx > cAx {
		bAx, cAx = cAx, bAx
	}
	var d, eB, eC [3]int
	d[axis], eB[bAx], eC[cAx] = sign, 1, 1
	S, B, C := g.Shape[axis], g.Shape[bAx], g.Shape[cAx]
	// cross(e_b, e_c) is +x, -y or +z for axis 0, 1, 2.
	crossSign := 1
	if axis == 1 {
		crossSign = -1
	}
	flip := crossSign*sign < 0
	planeOff := 0
	if sign > 0 {
		planeOff = 1
	}
	waterTop := axis == 1 && sign > 0 && m.anyWater
	keys := make([]int64, C)
	// Whether a face's shading stays the same along b and along c: a strip
	// beside a wall or a kerb darkens across its width only, so it can still
	// grow along its length without changing how it looks.
	evenB, evenC := make([]bool, C), make([]bool, C)
	cell := func(s, b, c int) [3]int {
		var p [3]int
		p[axis], p[bAx], p[cAx] = s, b, c
		return p
	}
	open := newOpenRuns()
	curS, curB := -1, -1
	var rowRuns []run
	closeRow := func(s, b int, runs []run) {
		nxt := newOpenRuns()
		for _, r := range runs {
			if !r.evenB {
				m.emit(axis, bAx, cAx, d, flip, planeOff, s, b, b+1, r.c0, r.c1, r.key) // shading varies along b
				continue
			}
			k := openKey{r.c0, r.c1, r.key}
			nxt.set(k, open.pop(k, b))
		}
		for _, k := range open.order {
			m.emit(axis, bAx, cAx, d, flip, planeOff, s, open.first[k], b, k.c0, k.c1, k.key)
		}
		open = nxt
	}
	flush := func(s, bEnd int) {
		for _, k := range open.order {
			m.emit(axis, bAx, cAx, d, flip, planeOff, s, open.first[k], bEnd, k.c0, k.c1, k.key)
		}
		open = newOpenRuns()
	}
	chunkedB := bAx != 1
	for s := range S {
		for b := range B {
			for c := range C {
				p := cell(s, b, c)
				v := g.V[g.Index(p[0], p[1], p[2])]
				keys[c] = -1
				if v == Air {
					continue
				}
				front := [3]int{p[0] + d[0], p[1] + d[1], p[2] + d[2]}
				nv := g.At(front[0], front[1], front[2])
				if !(nv == Air || (m.transparent[nv] && m.kindID[nv] != m.kindID[v])) {
					continue
				}
				if m.hideBottom && axis == 1 && sign < 0 && p[1] == 0 {
					continue // the ground's underside is never seen
				}
				occ := func(db, dc int) int {
					return b2i(m.opaqueAt([3]int{front[0] + db*eB[0] + dc*eC[0], front[1] + db*eB[1] + dc*eC[1],
						front[2] + db*eB[2] + dc*eC[2]}))
				}
				var lv [4]int
				for q, bc := range quadCorners {
					s1, s2 := occ(bc[0], 0), occ(0, bc[1])
					if s1 == 1 && s2 == 1 {
						lv[q] = 3
					} else {
						lv[q] = s1 + s2 + occ(bc[0], bc[1])
					}
				}
				ao := int64(lv[0] | lv[1]<<2 | lv[2]<<4 | lv[3]<<6)
				evenB[c] = lv[0] == lv[1] && lv[2] == lv[3]
				evenC[c] = lv[0] == lv[3] && lv[1] == lv[2]
				if waterTop {
					beside := func(db, dc int) bool {
						return m.opaqueAt([3]int{p[0] + db*eB[0] + dc*eC[0], p[1] + db*eB[1] + dc*eC[1],
							p[2] + db*eB[2] + dc*eC[2]})
					}
					var sh [4]int
					for q, bc := range quadCorners {
						sh[q] = b2i((beside(bc[0], 0) || beside(0, bc[1]) || beside(bc[0], bc[1])) && m.isWater[v])
					}
					ao |= int64(sh[0]<<8 | sh[1]<<9 | sh[2]<<10 | sh[3]<<11)
					evenB[c] = evenB[c] && sh[0] == sh[1] && sh[2] == sh[3]
					evenC[c] = evenC[c] && sh[0] == sh[3] && sh[1] == sh[2]
				}
				key := int64(v)<<12 | ao
				if m.field != nil && m.isVoxel[v] {
					key |= int64(m.lightRow(p, d, bAx, cAx).id) << 20 // lit quads stay inside one light cell
				}
				keys[c] = key
			}
			// Runs along c: a new one starts where the key (colour, shading
			// and light) changes, where shading varies along c, and at chunk
			// borders along X and Z.
			var runs []run
			for c := 0; c < C; {
				if keys[c] < 0 {
					c++
					continue
				}
				c1 := c + 1
				for c1 < C && evenC[c] && keys[c1] == keys[c] && !(cAx != 1 && c1%m.nChunk == 0) {
					c1++
				}
				runs = append(runs, run{c, c1, keys[c], evenB[c]})
				c = c1
			}
			if len(runs) == 0 {
				continue
			}
			if curS >= 0 {
				closeRow(curS, curB, rowRuns)
				// A gap of rows, a new slice or a chunk border ends every
				// open rectangle.
				if s != curS || b != curB+1 || (chunkedB && b%m.nChunk == 0) {
					flush(curS, curB+1)
				}
			}
			curS, curB = s, b
			rowRuns = runs
		}
	}
	if curS >= 0 {
		closeRow(curS, curB, rowRuns)
		flush(curS, curB+1)
	}
}

// emit writes one quad.
func (m *mesher) emit(axis, bAx, cAx int, d [3]int, flip bool, planeOff, s, b0, b1, c0, c1 int, k int64) {
	g := m.g
	colour := int((k >> 12) & 255)
	aokey := k & 4095
	var levels, shores [4]int
	for q := range 4 {
		levels[q] = int(aokey>>(2*q)) & 3
		shores[q] = int(aokey>>(8+q)) & 1
	}
	water := m.isWater[colour]
	var q [3]int
	q[axis], q[bAx], q[cAx] = s, b0, c0
	ck := chunkKey{q[0] / m.nChunk, q[2] / m.nChunk}
	parts := m.out[ck]
	if parts == nil {
		parts = chunkMesh{}
		m.out[ck] = parts
	}
	mesh := parts[m.kind[colour]]
	if mesh == nil {
		mesh = &voxMesh{seen: map[vertKey]uint32{}}
		parts[m.kind[colour]] = mesh
	}
	rgb := m.linear[colour]
	extra := [4]*[2]float64{m.neonUV2[colour], m.neonUV2[colour], m.neonUV2[colour], m.neonUV2[colour]}
	if m.field != nil && m.isVoxel[colour] {
		extra = m.quadLight(m.lightRow(q, d, bAx, cAx), b0, b1, c0, c1)
	}
	normal := [3]float64{float64(d[0]), float64(d[1]), float64(d[2])}
	var ids [4]uint32
	for i, bc := range [4][2]int{{b0, c0}, {b1, c0}, {b1, c1}, {b0, c1}} {
		var p [3]int
		p[axis], p[bAx], p[cAx] = s+planeOff, bc[0], bc[1]
		var pos, col [3]float64
		for k := range 3 {
			pos[k] = pyjson.RF(g.Lo[k] + float64(float64(p[k])*g.Voxel))
		}
		shade := aoLevels[levels[i]]
		for k := range 3 {
			col[k] = pyjson.RF(float64(rgb[k] * shade))
		}
		if water { // UV: flow, UV2: shore (the water shader has no grain)
			ids[i] = mesh.vert(pos, normal, col, m.flow[colour], &[2]float64{float64(shores[i]), 0})
		} else {
			uv := [2]float64{pyjson.RF(float64(bc[0]) / grainSize), pyjson.RF(float64(bc[1]) / grainSize)}
			ids[i] = mesh.vert(pos, normal, col, uv, extra[i])
		}
	}
	a0, a1, a2, a3 := ids[0], ids[1], ids[2], ids[3]
	// Split along the diagonal with the closer shading.
	tris := [6]uint32{a0, a1, a2, a0, a2, a3}
	if levels[0]+levels[2] > levels[1]+levels[3] {
		tris = [6]uint32{a1, a2, a3, a1, a3, a0}
	}
	if flip {
		tris = [6]uint32{tris[0], tris[2], tris[1], tris[3], tris[5], tris[4]}
	}
	mesh.idx = append(mesh.idx, tris[:]...)
}

// lightRowT is a lit face's light cell :
// the cell, the packed light at its four lattice points in quad corner
// order, and its merge id (0 dark, else 1 to 4 by the cell's parity).
type lightRowT struct {
	lb, lc int
	pts    [4]int64
	id     int
}

func (m *mesher) lightRow(q, d [3]int, bAx, cAx int) lightRowT {
	g, n := m.g, m.nLight
	lb, lc := q[bAx]/n, q[cAx]/n
	row := lightRowT{lb: lb, lc: lc}
	for k, o := range [4][2]int{{0, 0}, {1, 0}, {1, 1}, {0, 1}} {
		pb, pc := (lb+o[0])*n, (lc+o[1])*n // the lattice point, between cubes p - 1 and p
		var total [3]int32
		count := int32(0)
		for _, eb := range [2]int{-1, 0} {
			for _, ec := range [2]int{-1, 0} {
				at := [3]int{q[0] + d[0], q[1] + d[1], q[2] + d[2]}
				at[bAx], at[cAx] = pb+eb, pc+ec
				inside := true
				for j := range 3 {
					inside = inside && at[j] >= 0 && at[j] < g.Shape[j]
				}
				if !inside || m.opaque[g.Index(at[0], at[1], at[2])] {
					continue
				}
				count++
				if l, ok := m.field.at(at); ok {
					for ch := range 3 {
						total[ch] += l[ch]
					}
				}
			}
		}
		count = max(count, 1)
		var mean [3]int64
		for ch := range 3 {
			mean[ch] = int64(min((total[ch]+count/2)/count, lightMax))
		}
		row.pts[k] = mean[0] | mean[1]<<lightBits | mean[2]<<(2*lightBits)
	}
	if row.pts[0] != 0 || row.pts[1] != 0 || row.pts[2] != 0 || row.pts[3] != 0 {
		row.id = 1 + (lb%2)*2 + lc%2
	}
	return row
}

// quadLight is TEXCOORD_1 at a quad's corners, its
// light cell's lattice light blended to each corner.
func (m *mesher) quadLight(row lightRowT, b0, b1, c0, c1 int) [4]*[2]float64 {
	var out [4]*[2]float64
	if row.id == 0 {
		for i := range out {
			out[i] = &[2]float64{0, 0}
		}
		return out
	}
	n := m.nLight
	lb, lc := row.lb*n, row.lc*n
	var pts [4][3]float64
	for k := range 4 {
		for ch := range 3 {
			pts[k][ch] = float64((row.pts[k] >> (lightBits * ch)) & lightMax)
		}
	}
	mul := func(a, b float64) float64 { return float64(a * b) }
	for i, bc := range [4][2]int{{b0, c0}, {b1, c0}, {b1, c1}, {b0, c1}} {
		u := float64(bc[0]-lb) / float64(n)
		w := float64(bc[1]-lc) / float64(n)
		var rgb [3]int
		for ch := range 3 {
			t0 := mul(mul(1-u, 1-w), pts[0][ch])
			t1 := mul(mul(u, 1-w), pts[1][ch])
			t2 := mul(mul(u, w), pts[2][ch])
			t3 := mul(mul(1-u, w), pts[3][ch])
			rgb[ch] = pyjson.RoundHalfEven(float64(float64(t0+t1)+t2) + t3)
		}
		out[i] = &[2]float64{float64(rgb[0] | rgb[1]<<lightBits), float64(rgb[2])}
	}
	return out
}
