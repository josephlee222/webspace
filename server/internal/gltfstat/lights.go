package gltfstat

import (
	"fmt"
	"math"

	"github.com/josephlee222/webspace/server/internal/contract"
)

// mat4 is a column-major 4x4 matrix, as glTF writes them.
type mat4 [16]float64

var identity = mat4{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}

func (a mat4) mul(b mat4) mat4 {
	var m mat4
	for c := 0; c < 4; c++ {
		for r := 0; r < 4; r++ {
			var v float64
			for k := 0; k < 4; k++ {
				v += a[k*4+r] * b[c*4+k]
			}
			m[c*4+r] = v
		}
	}
	return m
}

func (a mat4) point(p [3]float64) [3]float64 {
	return [3]float64{
		a[0]*p[0] + a[4]*p[1] + a[8]*p[2] + a[12],
		a[1]*p[0] + a[5]*p[1] + a[9]*p[2] + a[13],
		a[2]*p[0] + a[6]*p[1] + a[10]*p[2] + a[14],
	}
}

// local is a node's own transform: its matrix, or T * R * S.
func local(d *doc, n int) mat4 {
	nd := d.Nodes[n]
	if len(nd.Matrix) == 16 {
		var m mat4
		copy(m[:], nd.Matrix)
		return m
	}
	m := identity
	if len(nd.Scale) == 3 {
		m[0], m[5], m[10] = nd.Scale[0], nd.Scale[1], nd.Scale[2]
	}
	if len(nd.Rotation) == 4 {
		x, y, z, w := nd.Rotation[0], nd.Rotation[1], nd.Rotation[2], nd.Rotation[3]
		r := mat4{
			1 - 2*(y*y+z*z), 2 * (x*y + z*w), 2 * (x*z - y*w), 0,
			2 * (x*y - z*w), 1 - 2*(x*x+z*z), 2 * (y*z + x*w), 0,
			2 * (x*z + y*w), 2 * (y*z - x*w), 1 - 2*(x*x+y*y), 0,
			0, 0, 0, 1,
		}
		m = r.mul(m)
	}
	if len(nd.Translation) == 3 {
		m[12], m[13], m[14] = nd.Translation[0], nd.Translation[1], nd.Translation[2]
	}
	return m
}

type box struct{ lo, hi [3]float64 }

type sphere struct {
	at   [3]float64
	r    float64 // +Inf: no range, lights everything
	kind string
}

// checkLights counts point and spot lights and finds mesh instances that
// more than contract.MaxLightsPerMesh of one kind reach (light range spheres against
// world-space bounding boxes from the POSITION accessors' min and max).
func checkLights(d *doc, s *Stats) {
	defs := d.Extensions.Lights.Lights
	if len(defs) == 0 {
		return
	}
	var lights []sphere
	var meshes []struct {
		node int
		box  box
	}
	var walk func(n, depth int, parent mat4)
	seen := make([]bool, len(d.Nodes))
	walk = func(n, depth int, parent mat4) {
		if n < 0 || n >= len(d.Nodes) || seen[n] || depth > maxDepth {
			return
		}
		seen[n] = true
		world := parent.mul(local(d, n))
		nd := d.Nodes[n]
		if l := nd.Extensions.Light; l != nil && l.Light >= 0 && l.Light < len(defs) {
			def := defs[l.Light]
			if def.Type == "point" || def.Type == "spot" {
				r := math.Inf(1)
				if def.Range != nil && *def.Range > 0 {
					r = *def.Range * maxScale(world)
				}
				lights = append(lights, sphere{at: world.point([3]float64{}), r: r, kind: def.Type})
			}
		}
		if m := nd.Mesh; m != nil && *m >= 0 && *m < len(d.Meshes) {
			if b, ok := meshBox(d, *m, world); ok {
				meshes = append(meshes, struct {
					node int
					box  box
				}{n, b})
			}
		}
		for _, c := range nd.Children {
			walk(c, depth+1, world)
		}
	}
	for _, n := range sceneRoots(d) {
		walk(n, 0, identity)
	}
	s.Lights = len(lights)
	if int64(len(lights))*int64(len(meshes)) > maxLightChecks {
		s.Notes = append(s.Notes, fmt.Sprintf("%d lights and %d meshes: too many to check which lights reach which mesh", len(lights), len(meshes)))
		return
	}
	for _, m := range meshes {
		count := map[string]int{}
		for _, l := range lights {
			if reaches(l, m.box) {
				count[l.kind]++
			}
		}
		for _, kind := range []string{"point", "spot"} {
			if count[kind] > contract.MaxLightsPerMesh {
				name := d.Nodes[m.node].Name
				if name == "" {
					name = fmt.Sprintf("node %d", m.node)
				}
				s.LitMeshes = append(s.LitMeshes, LitMesh{Node: name, Kind: kind, Lights: count[kind]})
			}
		}
	}
}

func sceneRoots(d *doc) []int {
	switch {
	case d.Scene != nil && *d.Scene >= 0 && *d.Scene < len(d.Scenes):
		return d.Scenes[*d.Scene].Nodes
	case len(d.Scenes) > 0:
		return d.Scenes[0].Nodes
	}
	return nil
}

// meshBox is the world-space box around every primitive's POSITION bounds.
func meshBox(d *doc, mesh int, world mat4) (box, bool) {
	b := box{lo: [3]float64{math.Inf(1), math.Inf(1), math.Inf(1)}, hi: [3]float64{math.Inf(-1), math.Inf(-1), math.Inf(-1)}}
	found := false
	for _, p := range d.Meshes[mesh].Primitives {
		a, ok := p.Attributes["POSITION"]
		if !ok || a < 0 || a >= len(d.Accessors) {
			continue
		}
		acc := d.Accessors[a]
		if len(acc.Min) != 3 || len(acc.Max) != 3 {
			continue
		}
		scale := 1.0
		if acc.Normalized {
			scale = normalizedScale(acc.ComponentType)
		}
		for i := 0; i < 8; i++ {
			var c [3]float64
			for k := 0; k < 3; k++ {
				if i&(1<<k) != 0 {
					c[k] = acc.Max[k] * scale
				} else {
					c[k] = acc.Min[k] * scale
				}
			}
			w := world.point(c)
			for k := 0; k < 3; k++ {
				b.lo[k] = math.Min(b.lo[k], w[k])
				b.hi[k] = math.Max(b.hi[k], w[k])
			}
		}
		found = true
	}
	return b, found
}

// normalizedScale turns a normalized integer accessor's min and max into
// floats (glTF: they are written in the integer type).
func normalizedScale(componentType int) float64 {
	switch componentType {
	case 5120:
		return 1.0 / 127
	case 5121:
		return 1.0 / 255
	case 5122:
		return 1.0 / 32767
	case 5123:
		return 1.0 / 65535
	}
	return 1
}

func maxScale(m mat4) float64 {
	sx := math.Sqrt(m[0]*m[0] + m[1]*m[1] + m[2]*m[2])
	sy := math.Sqrt(m[4]*m[4] + m[5]*m[5] + m[6]*m[6])
	sz := math.Sqrt(m[8]*m[8] + m[9]*m[9] + m[10]*m[10])
	return math.Max(sx, math.Max(sy, sz))
}

func reaches(l sphere, b box) bool {
	if math.IsInf(l.r, 1) {
		return true
	}
	var d2 float64
	for k := 0; k < 3; k++ {
		v := math.Max(b.lo[k]-l.at[k], math.Max(0, l.at[k]-b.hi[k]))
		d2 += v * v
	}
	return d2 < l.r*l.r
}
