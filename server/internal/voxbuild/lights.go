package voxbuild

import (
	"fmt"
	"math"
	"sort"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Lights: authored point and spot lights and the lights made from glowing
// voxels, written as KHR_lights_punctual. Energy is Godot's light energy (1 a
// bright lamp), range metres; flicker (0 to 1) wobbles a light like a flame,
// pulse (seconds) breathes it, night_only lights it after dusk, shadow asks
// for shadows (spots only, High tier only).

// The Mobile renderer lights a mesh with at most contract.MaxLightsPerMesh
// point and as many spot lights, so a build where more reach one chunk is
// refused. Glow cubes this near (metres) share one light.
const glowMergeM = 2.0

var (
	piF              = math.Pi
	degToRad         = piF / 180.0 // math.radians: x * (pi / 180) in float64
	candelaPerEnergy = 4 * piF
	lightTypes       = []string{"point", "spot"}
	lightRanges      = []struct {
		key    string
		lo, hi float64
	}{{"energy", 0, 16}, {"range", 0.1, 64}, {"flicker", 0, 1}, {"pulse", 0, 60}, {"yaw", -360, 360},
		{"pitch", -90, 90}, {"angle", 1, 89}}
)

// lightDefaults is lights.DEFAULTS, in its order.
func lightDefaults() *pyjson.Object {
	return pyjson.NewObject("color", "#fff0c8", "energy", pyjson.Float(1), "range", pyjson.Float(6),
		"flicker", pyjson.Float(0), "pulse", pyjson.Float(0), "night_only", false, "shadow", false,
		"yaw", pyjson.Float(0), "pitch", pyjson.Float(-90), "angle", pyjson.Float(35))
}

// Light is a checked light: every field set.
type Light struct {
	Name, Type        string
	Position          []any
	Color             string
	Energy, Range     any
	Flicker, Pulse    any
	Yaw, Pitch, Angle any
	NightOnly, Shadow bool
}

func radians(deg float64) float64 { return float64(deg * degToRad) }

// checkLight checks one light entry and fills in the defaults.
func checkLight(light *pyjson.Object, where string) (*Light, error) {
	out := lightDefaults()
	for _, k := range light.Keys() {
		v, _ := light.Get(k)
		out.Set(k, v)
	}
	name, ok := out.Get("name")
	if s, isStr := name.(string); !ok || !isStr || s == "" {
		return nil, &Error{where + ".name is required"}
	}
	typ := getOr(out, "type", "point")
	ts, _ := typ.(string)
	if typ != any(ts) || (ts != "point" && ts != "spot") {
		return nil, &Error{where + `.type must be "point" or "spot"`}
	}
	p, _ := out.Get("position")
	pos, isList := p.([]any)
	okPos := isList && len(pos) == 3
	for _, v := range pos {
		if _, isNum := pyjson.Number(v); !isNum {
			if _, isBool := v.(bool); !isBool {
				okPos = false
			}
		}
	}
	if !okPos {
		return nil, &Error{where + ".position must be [x, y, z] in metres"}
	}
	for _, rg := range lightRanges {
		v, _ := out.Get(rg.key)
		f, isNum := pyjson.Number(v)
		if !isNum || !(rg.lo <= f && f <= rg.hi) {
			return nil, &Error{fmt.Sprintf("%s.%s must be a number from %s to %s", where, rg.key, pyG(rg.lo), pyG(rg.hi))}
		}
	}
	cv, _ := out.Get("color")
	c, _ := cv.(string)
	if len(c) != 7 || c[0] != '#' || !isHex(c[1:]) {
		return nil, &Error{where + ".color must be a colour like #ffd9a0"}
	}
	var flags [2]bool
	for i, k := range []string{"night_only", "shadow"} {
		v, _ := out.Get(k)
		b, isBool := v.(bool)
		if !isBool {
			return nil, &Error{fmt.Sprintf("%s.%s must be true or false", where, k)}
		}
		flags[i] = b
	}
	if flags[1] && ts != "spot" {
		return nil, &Error{where + ".shadow: only spot lights cast shadows"}
	}
	get := func(k string) any { v, _ := out.Get(k); return v }
	return &Light{Name: name.(string), Type: ts, Position: pos, Color: c, Energy: get("energy"), Range: get("range"),
		Flicker: get("flicker"), Pulse: get("pulse"), Yaw: get("yaw"), Pitch: get("pitch"), Angle: get("angle"),
		NightOnly: flags[0], Shadow: flags[1]}, nil
}

func num(v any) float64 {
	f, _ := pyjson.Number(v)
	return f
}

// glowLights is one point light per cluster of glow
// cubes whose colour gives light, merged within glowMergeM metres.
func glowLights(g *Grid, layer string) ([]*Light, error) {
	idx := make([]int, 0, len(g.Pal.Light))
	for i := range g.Pal.Light {
		idx = append(idx, i)
	}
	sort.Ints(idx)
	var out []*Light
	for _, index := range idx {
		spec := g.Pal.Light[index]
		var centres [][3]float64
		g.each(func(x, y, z int, c uint8) {
			if int(c) == index {
				var p [3]float64
				for k, v := range [3]int{x, y, z} {
					p[k] = g.Lo[k] + float64((float64(v)+0.5)*g.Voxel)
				}
				centres = append(centres, p)
			}
		})
		if len(centres) == 0 {
			continue
		}
		hex := g.Pal.Hex[index]
		for i, cl := range glowClusters(centres) {
			pos := make([]any, 3)
			for k := range 3 {
				pos[k] = pyjson.Float(pyjson.RF(cl.total[k] / float64(cl.n)))
			}
			lt := pyjson.NewObject("name", fmt.Sprintf("%s_glow_%s_%d", layer, hex[1:], i), "type", "point",
				"position", pos, "color", hex)
			defaults := lightDefaults()
			for _, k := range spec.Keys() {
				if defaults.Has(k) && k != "yaw" && k != "pitch" && k != "angle" {
					v, _ := spec.Get(k)
					lt.Set(k, v)
				}
			}
			checked, err := checkLight(lt, layer+" glow light")
			if err != nil {
				return nil, err
			}
			out = append(out, checked)
		}
	}
	return out, nil
}

type glowCluster struct {
	total [3]float64
	n     int
}

func (c *glowCluster) centre() [3]float64 {
	return [3]float64{c.total[0] / float64(c.n), c.total[1] / float64(c.n), c.total[2] / float64(c.n)}
}

func glowCell(p [3]float64) [3]int {
	return [3]int{int(math.Floor(p[0] / glowMergeM)), int(math.Floor(p[1] / glowMergeM)),
		int(math.Floor(p[2] / glowMergeM))}
}

// glowClusters is each cube joins the first cluster (in
// the order they were made) whose centre is within glowMergeM, else
// starts one; clusters are found through a grid of glowMergeM cells.
func glowClusters(centres [][3]float64) []*glowCluster {
	var clusters []*glowCluster
	cells := map[[3]int]map[int]bool{}
	add := func(cell [3]int, i int) {
		if cells[cell] == nil {
			cells[cell] = map[int]bool{}
		}
		cells[cell][i] = true
	}
	for _, c := range centres {
		cc := glowCell(c)
		var near []int
		for dx := -1; dx <= 1; dx++ {
			for dy := -1; dy <= 1; dy++ {
				for dz := -1; dz <= 1; dz++ {
					for i := range cells[[3]int{cc[0] + dx, cc[1] + dy, cc[2] + dz}] {
						near = append(near, i)
					}
				}
			}
		}
		sort.Ints(near)
		joined := false
		for _, i := range near {
			cl := clusters[i]
			m := cl.centre()
			d := [3]float64{m[0] - c[0], m[1] - c[1], m[2] - c[2]}
			sq := float64(float64(float64(d[0]*d[0])+float64(d[1]*d[1])) + float64(d[2]*d[2]))
			if math.Sqrt(sq) <= glowMergeM {
				old := glowCell(m)
				for k := range 3 {
					cl.total[k] += c[k]
				}
				cl.n++
				if nw := glowCell(cl.centre()); nw != old {
					delete(cells[old], i)
					add(nw, i)
				}
				joined = true
				break
			}
		}
		if !joined {
			clusters = append(clusters, &glowCluster{total: c, n: 1})
			add(cc, len(clusters)-1)
		}
	}
	return clusters
}

// yawQuat is a turn of yaw degrees about +Y.
func yawQuat(yaw float64) []any {
	h := radians(yaw) / 2
	return []any{pyjson.Float(0), pyjson.Float(pyjson.RF(math.Sin(h))), pyjson.Float(0),
		pyjson.Float(pyjson.RF(math.Cos(h)))}
}

// yawPitchQuat turns -Z by pitch about X, then
// yaw about Y (degrees).
func yawPitchQuat(yaw, pitch float64) []any {
	hy, hp := radians(yaw)/2, radians(pitch)/2
	x1, y1, z1, w1 := 0.0, math.Sin(hy), 0.0, math.Cos(hy)
	x2, y2, z2, w2 := math.Sin(hp), 0.0, 0.0, math.Cos(hp)
	m := func(a, b float64) float64 { return float64(a * b) }
	q := [4]float64{
		float64(float64(m(w1, x2)+m(x1, w2))+m(y1, z2)) - m(z1, y2),
		float64(float64(m(w1, y2)-m(x1, z2))+m(y1, w2)) + m(z1, x2),
		float64(float64(m(w1, z2)+m(x1, y2))-m(y1, x2)) + m(z1, w2),
		float64(float64(m(w1, w2)-m(x1, x2))-m(y1, y2)) - m(z1, z2),
	}
	out := make([]any, 4)
	for i, v := range q {
		out[i] = pyjson.Float(pyjson.RF(v))
	}
	return out
}

func rList(v []any) []any {
	out := make([]any, len(v))
	for i, x := range v {
		out[i] = pyjson.R(x)
	}
	return out
}

// lightsToGLTF is KHR_lights_punctual entries and nodes.
func lightsToGLTF(lights []*Light) (defs, nodes []any) {
	for _, lt := range lights {
		rgb := make([]any, 3)
		for k := range 3 {
			var n int
			fmt.Sscanf(lt.Color[1+2*k:3+2*k], "%02x", &n)
			rgb[k] = pyjson.Float(pyjson.RF(float64(n) / 255))
		}
		d := pyjson.NewObject("name", lt.Name, "type", lt.Type, "color", rgb,
			"intensity", pyjson.Float(pyjson.RF(num(lt.Energy)*candelaPerEnergy)), "range", pyjson.R(lt.Range))
		node := pyjson.NewObject("name", lt.Name, "translation", rList(lt.Position),
			"extensions", pyjson.NewObject("KHR_lights_punctual", pyjson.NewObject("light", pyjson.Int(len(defs)))))
		if lt.Type == "spot" {
			outer := radians(num(lt.Angle))
			d.Set("spot", pyjson.NewObject("innerConeAngle", pyjson.Float(pyjson.RF(outer*0.7)),
				"outerConeAngle", pyjson.Float(pyjson.RF(outer))))
			node.Set("rotation", yawPitchQuat(num(lt.Yaw), num(lt.Pitch)))
		}
		extras := pyjson.NewObject()
		if pyjson.Truthy(lt.Flicker) {
			extras.Set("ws:flicker", pyjson.R(lt.Flicker))
		}
		if pyjson.Truthy(lt.Pulse) {
			extras.Set("ws:pulse", pyjson.R(lt.Pulse))
		}
		if lt.NightOnly {
			extras.Set("ws:night_only", true)
		}
		if lt.Shadow {
			extras.Set("ws:shadow", true)
		}
		if extras.Len() > 0 {
			node.Set("extras", extras)
		}
		defs = append(defs, d)
		nodes = append(nodes, node)
	}
	return defs, nodes
}

// reaches: the light's range touches the box.
func (lt *Light) reaches(lo, hi [3]float64) bool {
	d2 := 0.0
	r := num(lt.Range)
	for k := range 3 {
		p := num(lt.Position[k])
		v := max(lo[k]-p, 0, p-hi[k])
		d2 += float64(v * v)
	}
	return d2 < float64(r*r)
}
