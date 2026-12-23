package voxbuild

import (
	_ "embed"
	"fmt"
	"math"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// The scene: voxel layers and props, colliders, spawns, portals, panes and lights,
// written by GLB as one scene.glb.

// grainPNG is the 16 x 16 light grey noise tile (88 to 100 %) every voxel
// material but water multiplies: a little life per cube.
//
//go:embed voxel_grain.png
var grainPNG []byte

// Edge walls: avatars-only walls round the colliders.
const (
	edgeExtra = "ws:blocks"
	edgeThick = 1.0
	edgeAbove = 6.0
)

type layer struct {
	name        string
	grid        *Grid
	from, until any // ws:visible_from / ws:visible_until, nil for none
	chunk       float64
	mesh        meshed
}

type prop struct {
	name string
	grid *Grid
	t    []any // Floats
	yaw  float64
	mesh meshed
}

type collider struct {
	name  string
	shape *pyjson.Object // the OMI_physics_shape entry; convex ones carry "hull" (an index) until written
	t     []any
	yaw   any
}

type hull struct {
	name string
	pts  [][]any
}

type spawn struct {
	name, title string
	t           []any
	yaw         any
}

// Seats (OMI_seat): the default height of a seat's
// top over the floor, its depth front to back, and how far ahead the feet go.
const (
	seatDepth = 0.4
	seatFeet  = 0.1
)

type seat struct {
	name   string
	t      []any
	yaw    any
	height float64
}

// seatPoints is OMI_seat's back, foot and knee for a
// seat facing -Z with its top middle at the node.
func seatPoints(height float64) *pyjson.Object {
	half := seatDepth / 2
	feet := -half - seatFeet
	return pyjson.NewObject("back", floats(0, 0, pyjson.RF(half)),
		"foot", floats(0, pyjson.RF(-height), pyjson.RF(feet)),
		"knee", floats(0, 0, pyjson.RF(-half)))
}

type link struct {
	name, uri, title string
	t                []any
	yaw              any
	size             []any // nil for none
	style            *pyjson.Object
}

type pane struct {
	name       string
	t          []any
	yaw, pitch float64
	size       []any
}

// Scene is what one scene.glb is made of.
type Scene struct {
	Name           string
	voxelMaterials *pyjson.Object // nil: the defaults
	edges          string
	layers         []*layer
	props          []*prop
	pictures       []*picture
	lanes          []*lane
	colliders      []*collider
	hulls          []hull // convex collider points
	// What the districts add (addBuilt): colliders for nav "auto", their
	// hulls numbered after the scene's own, and boxes for the edge walls.
	farColliders []*collider
	farHulls     []hull
	edgeBoxes    []box3
	spawns       []*spawn
	seats        []*seat
	links        []*link
	panes        []*pane
	lights       []*Light
	anims        *animTable
	glowLights   bool
	meshedAll    bool
	sceneLogic
}

// NewScene makes an empty scene named name (the source folder's name).
func NewScene(name string) *Scene {
	return &Scene{Name: name, edges: "wall", glowLights: true}
}

func floats(v ...float64) []any {
	out := make([]any, len(v))
	for i, f := range v {
		out[i] = pyjson.Float(f)
	}
	return out
}

func (s *Scene) colBox(name string, center, size []any, yaw any) {
	s.colliders = append(s.colliders, &collider{name: name, t: center, yaw: yaw,
		shape: pyjson.NewObject("type", "box", "box", pyjson.NewObject("size", rList(size)))})
}

func (s *Scene) colCyl(name string, base []any, radius, height any) {
	h := num(height)
	t := []any{base[0], pyjson.Float(num(base[1]) + float64(h/2)), base[2]}
	s.colliders = append(s.colliders, &collider{name: name, t: t, yaw: pyjson.Float(0),
		shape: pyjson.NewObject("type", "cylinder", "cylinder", pyjson.NewObject("radius", pyjson.R(radius),
			"height", pyjson.R(height)))})
}

func (s *Scene) colSphere(name string, center []any, radius any) {
	s.colliders = append(s.colliders, &collider{name: name, t: center, yaw: pyjson.Float(0),
		shape: pyjson.NewObject("type", "sphere", "sphere", pyjson.NewObject("radius", pyjson.R(radius)))})
}

func (s *Scene) colHull(name string, center []any, points [][]any, yaw any) {
	s.hulls = append(s.hulls, hull{name, points})
	s.colliders = append(s.colliders, &collider{name: name, t: center, yaw: yaw,
		shape: pyjson.NewObject("type", "convex", "hull", pyjson.Int(len(s.hulls)-1))})
}

// autoBoxes is few non-overlapping boxes over the
// cells, each grown along x, then z, then y (low inclusive, high
// exclusive).
func autoBoxes(occ []bool, shape [3]int) [][2][3]int {
	nx, ny, nz := shape[0], shape[1], shape[2]
	at := func(i, j, k int) int { return (i*ny+j)*nz + k }
	var boxes [][2][3]int
	for i := range nx {
		for j := range ny {
			for k := range nz {
				if !occ[at(i, j, k)] {
					continue
				}
				i2 := i + 1
				for i2 < nx && occ[at(i2, j, k)] {
					i2++
				}
				all := func(i0, i1, j0, j1, k0, k1 int) bool {
					for a := i0; a < i1; a++ {
						for b := j0; b < j1; b++ {
							for c := k0; c < k1; c++ {
								if !occ[at(a, b, c)] {
									return false
								}
							}
						}
					}
					return true
				}
				k2 := k + 1
				for k2 < nz && all(i, i2, j, j+1, k2, k2+1) {
					k2++
				}
				j2 := j + 1
				for j2 < ny && all(i, i2, j2, j2+1, k, k2) {
					j2++
				}
				for a := i; a < i2; a++ {
					for b := j; b < j2; b++ {
						for c := k; c < k2; c++ {
							occ[at(a, b, c)] = false
						}
					}
				}
				boxes = append(boxes, [2][3]int{{i, j, k}, {i2, j2, k2}})
			}
		}
	}
	return boxes
}

// addAutoColliders is boxes over the solid
// cubes (water lets people wade), moved by offset (a prop's position).
func (s *Scene) addAutoColliders(name string, g *Grid, offset [3]float64) (int, error) {
	occ := make([]bool, len(g.V))
	for i, c := range g.V {
		occ[i] = c != Air && g.Pal.Material[c] != "water"
	}
	boxes := autoBoxes(occ, g.Shape)
	if len(boxes) > contract.MaxAutoBoxes {
		return 0, &Error{fmt.Sprintf("layer %s: %d collider boxes (at most %d); set its collide to \"none\" and move "+
			"small decoration into its own layer, or add colliders by hand", name, len(boxes), contract.MaxAutoBoxes)}
	}
	v := g.Voxel
	for n, b := range boxes {
		centre, size := make([]any, 3), make([]any, 3)
		for k := range 3 {
			c := float64(float64(v*float64(b[0][k]+b[1][k])) / 2)
			centre[k] = pyjson.Float(float64(offset[k]+g.Lo[k]) + c)
			size[k] = pyjson.Float(float64(v * float64(b[1][k]-b[0][k])))
		}
		s.colBox(fmt.Sprintf("%s_%d", name, n), centre, size, pyjson.Float(0))
	}
	return len(boxes), nil
}

// colliderBounds is the box round every
// collider, turned shapes by their turned corners; ok is false without any.
func (s *Scene) colliderBounds() (lo, hi [3]float64, ok bool) {
	for k := range 3 {
		lo[k], hi[k] = math.Inf(1), math.Inf(-1)
	}
	for _, c := range s.colliders {
		typ, _ := c.shape.Get("type")
		var pts [][3]float64
		corners := func(hx, hy, hz float64) {
			for _, x := range [2]float64{-hx, hx} {
				for _, y := range [2]float64{-hy, hy} {
					for _, z := range [2]float64{-hz, hz} {
						pts = append(pts, [3]float64{x, y, z})
					}
				}
			}
		}
		switch typ {
		case "box":
			b, _ := c.shape.Get("box")
			sz, _ := b.(*pyjson.Object).Get("size")
			l := sz.([]any)
			corners(num(l[0])/2, num(l[1])/2, num(l[2])/2)
		case "cylinder":
			cy, _ := c.shape.Get("cylinder")
			rv, _ := cy.(*pyjson.Object).Get("radius")
			hv, _ := cy.(*pyjson.Object).Get("height")
			corners(num(rv), num(hv)/2, num(rv))
		case "sphere":
			sp, _ := c.shape.Get("sphere")
			rv, _ := sp.(*pyjson.Object).Get("radius")
			corners(num(rv), num(rv), num(rv))
		default:
			hv, _ := c.shape.Get("hull")
			for _, p := range s.hulls[int(hv.(pyjson.Int))].pts {
				pts = append(pts, [3]float64{num(p[0]), num(p[1]), num(p[2])})
			}
		}
		a := radians(num(c.yaw))
		cy, sy := math.Cos(a), math.Sin(a)
		t := [3]float64{num(c.t[0]), num(c.t[1]), num(c.t[2])}
		for _, p := range pts {
			x, y, z := p[0], p[1], p[2]
			w := [3]float64{
				float64(t[0]+float64(x*cy)) + float64(z*sy),
				t[1] + y,
				float64(t[2]-float64(x*sy)) + float64(z*cy),
			}
			for k := range 3 {
				lo[k], hi[k] = min(lo[k], w[k]), max(hi[k], w[k])
			}
		}
	}
	return lo, hi, len(s.colliders) > 0
}

type edgeWall struct {
	name string
	t    [3]float64
	size [3]float64
}

// edgeWalls is SpaceScene.edge_walls.
func (s *Scene) edgeWalls() []edgeWall {
	if s.edges != "wall" {
		return nil
	}
	all := emptyBox()
	lo, hi, ok := s.colliderBounds()
	if ok {
		all.add(lo, hi)
	}
	for _, b := range s.edgeBoxes {
		all.add(b.lo, b.hi)
	}
	if !ok && len(s.edgeBoxes) == 0 {
		return nil
	}
	x0, y0, z0, x1, y1, z1 := all.lo[0], all.lo[1], all.lo[2], all.hi[0], all.hi[1], all.hi[2]
	t := edgeThick
	ylo, yhi := y0, y1+edgeAbove
	cy, h := (ylo+yhi)/2, yhi-ylo
	w, d := x1-x0+2*t, z1-z0
	cx, cz := (x0+x1)/2, (z0+z1)/2
	return []edgeWall{
		{"north", [3]float64{cx, cy, z0 - t/2}, [3]float64{w, h, t}},
		{"south", [3]float64{cx, cy, z1 + t/2}, [3]float64{w, h, t}},
		{"west", [3]float64{x0 - t/2, cy, cz}, [3]float64{t, h, d}},
		{"east", [3]float64{x1 + t/2, cy, cz}, [3]float64{t, h, d}},
	}
}

// spillInto is neon spill from the other layers
// shown at the same distances.
func (s *Scene) spillInto(l *layer) []spillSource {
	var out []spillSource
	for _, o := range s.layers {
		if o != l && pyjson.Equal(o.from, l.from) && pyjson.Equal(o.until, l.until) && len(o.grid.Pal.Neon) > 0 {
			out = append(out, neonSources(o.grid)...)
		}
	}
	return out
}

// meshAll meshes the layers, then the props, in order (the neon
// animation table fills in that order).
func (s *Scene) meshAll() error {
	if s.meshedAll {
		return nil
	}
	for _, l := range s.layers {
		if len(l.grid.Pal.Neon) > 0 && s.anims == nil {
			s.anims = &animTable{}
		}
		m, err := meshGrid(l.grid, l.chunk, s.voxelMaterials, s.anims, s.spillInto(l), true)
		if err != nil {
			return err
		}
		l.mesh = m
	}
	for _, p := range s.props {
		if len(p.grid.Pal.Neon) > 0 && s.anims == nil {
			s.anims = &animTable{}
		}
		m, err := meshGrid(p.grid, 16, s.voxelMaterials, s.anims, nil, true)
		if err != nil {
			return err
		}
		p.mesh = m
	}
	for _, p := range s.pictures {
		if p.grid == nil {
			continue
		}
		m, err := meshGrid(p.grid, 16, s.voxelMaterials, s.anims, nil, true)
		if err != nil {
			return err
		}
		p.mesh = m
	}
	for _, lm := range s.laneModels() {
		if len(lm.grid.Pal.Neon) > 0 && s.anims == nil {
			s.anims = &animTable{}
		}
		m, err := meshGrid(lm.grid, trafficChunk, s.voxelMaterials, s.anims, nil, false) // drones are seen from below
		if err != nil {
			return err
		}
		lm.mesh = m
	}
	s.meshedAll = true
	return nil
}

// Triangles is every triangle the file holds.
func (s *Scene) Triangles() int {
	n := 0
	for _, m := range s.meshes() {
		for _, parts := range m {
			for _, vm := range parts {
				n += vm.triangles()
			}
		}
	}
	return n + pictureTriangles*len(s.pictures)
}

func (s *Scene) meshes() []meshed {
	var out []meshed
	for _, l := range s.layers {
		out = append(out, l.mesh)
	}
	for _, p := range s.props {
		out = append(out, p.mesh)
	}
	for _, p := range s.pictures {
		out = append(out, p.mesh)
	}
	for _, lm := range s.laneModels() {
		out = append(out, lm.mesh)
	}
	return out
}

// allLights is the authored lights, then the glow
// lights of each layer shown from near (not far level-of-detail copies).
func (s *Scene) allLights() ([]*Light, error) {
	out := append([]*Light(nil), s.lights...)
	if !s.glowLights {
		return out, nil
	}
	for _, l := range s.layers {
		if l.from == nil {
			gl, err := glowLights(l.grid, l.name)
			if err != nil {
				return nil, err
			}
			out = append(out, gl...)
		}
	}
	return out, nil
}

func specGet(spec *pyjson.Object, key string, def any) any { return getOr(spec, key, def) }

// GLB writes the scene as a .glb, generator naming
// what made it.
func (s *Scene) GLB(generator string) ([]byte, error) {
	if err := s.meshAll(); err != nil {
		return nil, err
	}
	g := &glbWriter{}
	images, textures := []any{}, []any{}
	samplers := []any{pyjson.NewObject("magFilter", pyjson.Int(9729), "minFilter", pyjson.Int(9987),
		"wrapS", pyjson.Int(10497), "wrapT", pyjson.Int(10497))}
	if len(s.layers) > 0 || len(s.props) > 0 || len(s.lanes) > 0 {
		samplers = append(samplers, pyjson.NewObject("magFilter", pyjson.Int(9728), "minFilter", pyjson.Int(9986),
			"wrapS", pyjson.Int(10497), "wrapT", pyjson.Int(10497)))
		images = append(images, pyjson.NewObject("name", "voxel_grain", "bufferView", pyjson.Int(g.view(grainPNG, 0)),
			"mimeType", "image/png"))
		textures = append(textures, pyjson.NewObject("sampler", pyjson.Int(1), "source", pyjson.Int(0)))
	}
	materials := []any{}
	voxMat := map[string]int{}
	wsMaterial := false
	if len(s.layers) > 0 || len(s.props) > 0 || len(s.lanes) > 0 {
		used := map[string]bool{}
		lit := false
		for _, m := range s.meshes() {
			for _, parts := range m {
				for k, vm := range parts {
					if vm.triangles() > 0 {
						used[k] = true
					}
					if k == "voxel" && len(vm.uv2) > 0 {
						lit = true
					}
				}
			}
		}
		kinds := s.voxelMaterials.Copy()
		if kinds.Len() == 0 {
			kinds = defaultMaterials()
		}
		settings := materialSettings(s.voxelMaterials)
		for _, k := range []string{"neon", "holo"} {
			if used[k] && !kinds.Has(k) {
				v, _ := settings.Get(k)
				kinds.Set(k, v)
			}
		}
		for _, kind := range kinds.Keys() {
			sv, _ := kinds.Get(kind)
			spec, ok := sv.(*pyjson.Object)
			if !ok {
				return nil, &Error{fmt.Sprintf("materials.%s must be an object of material settings", kind)}
			}
			alpha := specGet(spec, "alpha", pyjson.Float(1))
			pbr := pyjson.NewObject("baseColorFactor", []any{pyjson.Float(1), pyjson.Float(1), pyjson.Float(1), alpha},
				"metallicFactor", specGet(spec, "metal", pyjson.Float(0)),
				"roughnessFactor", specGet(spec, "rough", pyjson.Float(0.9)))
			if pyjson.Truthy(specGet(spec, "grain", true)) {
				pbr.Set("baseColorTexture", pyjson.NewObject("index", pyjson.Int(0)))
			}
			m := pyjson.NewObject("name", "voxel_"+kind, "pbrMetallicRoughness", pbr)
			if e := specGet(spec, "emissive", nil); pyjson.Truthy(e) {
				l, ok := e.([]any)
				if !ok {
					return nil, &Error{fmt.Sprintf("materials.%s.emissive must be a list of 3 numbers", kind)}
				}
				m.Set("emissiveFactor", append([]any(nil), l...))
			}
			if a, ok := pyjson.Number(alpha); !ok {
				return nil, &Error{fmt.Sprintf("materials.%s.alpha must be a number", kind)}
			} else if a < 1 {
				m.Set("alphaMode", "BLEND")
			}
			switch {
			case kind == "water":
				m.Set("extensions", pyjson.NewObject("WS_material", pyjson.NewObject("kind", "water",
					"flow", "TEXCOORD_0", "shore", "TEXCOORD_1")))
				wsMaterial = true
			case kind == "neon" || kind == "holo":
				ws := pyjson.NewObject("kind", kind, "strength", "TEXCOORD_1")
				if s.anims != nil && len(s.anims.rows) > 0 {
					rows := make([]any, len(s.anims.rows))
					for i, a := range s.anims.rows {
						rows[i] = pyjson.NewObject("kind", a.Kind, "speed", pyjson.Float(pyjson.RF(a.Speed)),
							"phase", pyjson.Float(pyjson.RF(a.Phase)))
					}
					ws.Set("anims", rows)
				}
				m.Set("extensions", pyjson.NewObject("WS_material", ws))
				wsMaterial = true
			case kind == "voxel" && lit:
				m.Set("extensions", pyjson.NewObject("WS_material", pyjson.NewObject("kind", "voxel",
					"light", "TEXCOORD_1")))
				wsMaterial = true
			}
			materials = append(materials, m)
			voxMat[kind] = len(materials) - 1
		}
	}

	meshes, nodes, roots := []any{}, []any{}, []any{}
	addNode := func(n *pyjson.Object) pyjson.Int {
		nodes = append(nodes, n)
		return pyjson.Int(len(nodes) - 1)
	}
	voxelChildren := func(name string, m meshed) []any {
		var children []any
		for _, ck := range m.sortedKeys() {
			parts := m[ck]
			var prims []any
			for _, kind := range parts.sortedKinds() {
				vm := parts[kind]
				if vm.triangles() == 0 {
					continue
				}
				attrs := pyjson.NewObject(
					"POSITION", pyjson.Int(g.floats(flat3(vm.pos), 3, "VEC3", true)),
					"NORMAL", pyjson.Int(g.floats(flat3(vm.nrm), 3, "VEC3", false)),
					"COLOR_0", pyjson.Int(g.floats(flat3(vm.col), 3, "VEC3", false)),
					"TEXCOORD_0", pyjson.Int(g.floats(flat2(vm.uv), 2, "VEC2", false)))
				prim := pyjson.NewObject("attributes", attrs, "indices", pyjson.Int(g.indices(vm.idx)),
					"material", pyjson.Int(voxMat[kind]))
				if len(vm.uv2) > 0 {
					attrs.Set("TEXCOORD_1", pyjson.Int(g.floats(flat2(vm.uv2), 2, "VEC2", false)))
				}
				prims = append(prims, prim)
			}
			if len(prims) > 0 {
				cn := fmt.Sprintf("%s_%d_%d", name, ck[0], ck[1])
				meshes = append(meshes, pyjson.NewObject("name", cn, "primitives", prims))
				children = append(children, addNode(pyjson.NewObject("name", cn, "mesh", pyjson.Int(len(meshes)-1))))
			}
		}
		return children
	}
	for _, l := range s.layers {
		children := voxelChildren(l.name, l.mesh)
		node := pyjson.NewObject("name", l.name)
		if len(children) > 0 {
			node.Set("children", children)
		}
		extras := pyjson.NewObject()
		if l.from != nil {
			extras.Set("ws:visible_from", pyjson.R(l.from))
		}
		if l.until != nil {
			extras.Set("ws:visible_until", pyjson.R(l.until))
		}
		if extras.Len() > 0 {
			node.Set("extras", extras)
		}
		roots = append(roots, addNode(node))
	}
	for _, p := range s.props {
		node := pyjson.NewObject("name", p.name)
		if anyTruthy(p.t) {
			node.Set("translation", p.t)
		}
		if p.yaw != 0 {
			node.Set("rotation", yawQuat(p.yaw))
		}
		if children := voxelChildren(p.name, p.mesh); len(children) > 0 {
			node.Set("children", children)
		}
		roots = append(roots, addNode(node))
	}
	assets := &pictureAssets{g: g, images: &images, textures: &textures, samplers: &samplers, materials: &materials,
		texture: map[[32]byte]int{}, material: map[string]int{}, sampler: map[bool]int{}}
	for _, p := range s.pictures {
		children := voxelChildren(p.name, p.mesh)
		meshes = append(meshes, pyjson.NewObject("name", p.name+"_picture", "primitives", []any{p.quad(g, assets.add(p))}))
		children = append(children, addNode(pyjson.NewObject("name", p.name+"_picture", "mesh", pyjson.Int(len(meshes)-1))))
		node := pyjson.NewObject("name", p.name, "translation", p.t)
		if p.yaw != 0 {
			node.Set("rotation", yawQuat(p.yaw))
		}
		node.Set("children", children)
		roots = append(roots, addNode(node))
	}
	roots = append(roots, s.laneNodes(addNode, voxelChildren)...)

	// Collision: one static body with a child node per shape.
	var hullMeshes []int
	for _, h := range s.hulls {
		rows := make([][]any, len(h.pts))
		for j, q := range h.pts {
			rows[j] = rList(q)
		}
		prim := pyjson.NewObject("attributes", pyjson.NewObject("POSITION", pyjson.Int(g.numbers(rows, "VEC3"))))
		prim.Set("indices", pyjson.Int(g.indices([]uint32{0, 1, 4, 1, 5, 4, 0, 2, 1, 1, 2, 3, 2, 4, 5, 2, 5, 3, 0, 4, 2,
			1, 3, 5})))
		meshes = append(meshes, pyjson.NewObject("name", h.name+"_hull", "primitives", []any{prim}))
		hullMeshes = append(hullMeshes, len(meshes)-1)
	}
	shapes := []any{}
	var colChildren []any
	for _, c := range s.colliders {
		shape := c.shape.Copy()
		if typ, _ := shape.Get("type"); typ == "convex" {
			h, _ := shape.Get("hull")
			shape = pyjson.NewObject("type", "convex", "convex", pyjson.NewObject("mesh",
				pyjson.Int(hullMeshes[int(h.(pyjson.Int))])))
		}
		shapes = append(shapes, shape)
		node := pyjson.NewObject("name", "col_"+c.name, "translation", rList(c.t),
			"extensions", pyjson.NewObject("OMI_physics_body", pyjson.NewObject("collider",
				pyjson.NewObject("shape", pyjson.Int(len(shapes)-1)))))
		if pyjson.Truthy(c.yaw) {
			node.Set("rotation", yawQuat(num(c.yaw)))
		}
		colChildren = append(colChildren, addNode(node))
	}
	static := func() *pyjson.Object {
		return pyjson.NewObject("OMI_physics_body", pyjson.NewObject("motion", pyjson.NewObject("type", "static")))
	}
	if len(colChildren) > 0 {
		roots = append(roots, addNode(pyjson.NewObject("name", "Colliders", "children", colChildren,
			"extensions", static())))
	}
	var wallChildren []any
	for _, w := range s.edgeWalls() {
		shapes = append(shapes, pyjson.NewObject("type", "box", "box", pyjson.NewObject("size",
			floats(pyjson.RF(w.size[0]), pyjson.RF(w.size[1]), pyjson.RF(w.size[2])))))
		wallChildren = append(wallChildren, addNode(pyjson.NewObject("name", "edge_"+w.name,
			"translation", floats(pyjson.RF(w.t[0]), pyjson.RF(w.t[1]), pyjson.RF(w.t[2])),
			"extensions", pyjson.NewObject("OMI_physics_body", pyjson.NewObject("collider",
				pyjson.NewObject("shape", pyjson.Int(len(shapes)-1)))))))
	}
	if len(wallChildren) > 0 {
		roots = append(roots, addNode(pyjson.NewObject("name", "EdgeWalls", "children", wallChildren,
			"extras", pyjson.NewObject(edgeExtra, "avatars"), "extensions", static())))
	}
	for _, sp := range s.spawns {
		roots = append(roots, addNode(pyjson.NewObject("name", sp.name, "translation", rList(sp.t),
			"rotation", yawQuat(num(sp.yaw)), "extensions", pyjson.NewObject("OMI_spawn_point",
				pyjson.NewObject("title", sp.title)))))
	}
	for _, ln := range s.links {
		node := pyjson.NewObject("name", ln.name, "translation", rList(ln.t),
			"extensions", pyjson.NewObject("OMI_link", pyjson.NewObject("uri", ln.uri)))
		if pyjson.Truthy(ln.yaw) {
			node.Set("rotation", yawQuat(num(ln.yaw)))
		}
		extras := pyjson.NewObject()
		if ln.title != "" {
			extras.Set("ws:title", ln.title)
		}
		if len(ln.size) > 0 {
			extras.Set("ws:portal_size", rList(ln.size))
		}
		if ln.style.Len() > 0 {
			extras.Set("ws:portal_style", ln.style)
		}
		if extras.Len() > 0 {
			node.Set("extras", extras)
		}
		roots = append(roots, addNode(node))
	}
	for i, pn := range s.panes {
		node := pyjson.NewObject("name", fmt.Sprintf("Pane_%s_%d", pn.name, i), "translation", rList(pn.t),
			"extensions", pyjson.NewObject("WS_pane", pyjson.NewObject("pane", pn.name, "size", pn.size)))
		if pn.yaw != 0 || pn.pitch != 0 {
			node.Set("rotation", yawPitchQuat(pn.yaw, -pn.pitch))
		}
		roots = append(roots, addNode(node))
	}
	for _, st := range s.seats {
		node := pyjson.NewObject("name", st.name, "translation", rList(st.t),
			"extensions", pyjson.NewObject("OMI_seat", seatPoints(st.height)))
		if pyjson.Truthy(st.yaw) {
			node.Set("rotation", yawQuat(num(st.yaw)))
		}
		roots = append(roots, addNode(node))
	}
	rootExt := pyjson.NewObject("OMI_physics_shape", pyjson.NewObject("shapes", shapes))
	lights, err := s.allLights()
	if err != nil {
		return nil, err
	}
	if len(lights) > 0 {
		defs, lnodes := lightsToGLTF(lights)
		rootExt.Set("KHR_lights_punctual", pyjson.NewObject("lights", defs))
		children := make([]any, len(lnodes))
		for i, n := range lnodes {
			children[i] = addNode(n.(*pyjson.Object))
		}
		roots = append(roots, addNode(pyjson.NewObject("name", "Lights", "children", children)))
	}
	if err := checkNodeNames(nodes); err != nil {
		return nil, err
	}
	usedExt := []any{"OMI_physics_body", "OMI_physics_shape", "OMI_spawn_point"}
	if len(s.links) > 0 {
		usedExt = append(usedExt, "OMI_link")
	}
	if len(lights) > 0 {
		usedExt = append(usedExt, "KHR_lights_punctual")
	}
	if wsMaterial {
		usedExt = append(usedExt, "WS_material")
	}
	if len(s.panes) > 0 {
		usedExt = append(usedExt, "WS_pane")
	}
	if len(s.seats) > 0 {
		usedExt = append(usedExt, "OMI_seat")
	}
	doc := pyjson.NewObject(
		"asset", pyjson.NewObject("version", "2.0", "generator", generator),
		"extensionsUsed", usedExt,
		"extensions", rootExt,
		"scene", pyjson.Int(0),
		"scenes", []any{pyjson.NewObject("name", s.Name, "nodes", roots)},
		"nodes", nodes,
		"meshes", meshes,
		"materials", materials)
	if len(textures) > 0 {
		doc.Set("textures", textures)
		doc.Set("images", images)
		doc.Set("samplers", samplers)
	}
	doc.Set("accessors", g.accessors)
	doc.Set("bufferViews", g.views)
	doc.Set("buffers", []any{pyjson.NewObject("byteLength", pyjson.Int(len(g.bin)+(4-len(g.bin)%4)%4))})
	return packGLB(doc, g.bin), nil
}

// checkNodeNames refuses two nodes of one name when either is a spawn,
// portal, collider, pane or another node with an extension: those are found
// by name, and `build.py pack` puts their extensions back by name (a layer
// called like a spawn included).
func checkNodeNames(nodes []any) error {
	count := map[string]int{}
	for _, n := range nodes {
		count[strOf(get(n.(*pyjson.Object), "name"))]++
	}
	for _, n := range nodes {
		o := n.(*pyjson.Object)
		if name := strOf(get(o, "name")); name != "" && o.Has("extensions") && count[name] > 1 {
			return errf("the name %s is used %d times; a spawn, portal, collider or pane needs a name nothing else has",
				pyjson.ReprString(name), count[name])
		}
	}
	return nil
}

func anyTruthy(v []any) bool {
	for _, x := range v {
		if pyjson.Truthy(x) {
			return true
		}
	}
	return false
}

func flat3(rows [][3]float64) []float64 {
	out := make([]float64, 0, 3*len(rows))
	for _, r := range rows {
		out = append(out, r[0], r[1], r[2])
	}
	return out
}

func flat2(rows [][2]float64) []float64 {
	out := make([]float64, 0, 2*len(rows))
	for _, r := range rows {
		out = append(out, r[0], r[1])
	}
	return out
}
