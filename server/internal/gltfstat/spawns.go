package gltfstat

import (
	"encoding/json"
	"math"
)

// Arrival camera check (v0.3.1). The app's camera sits CameraBack metres
// behind an avatar's head; a spawn placed just in front of a portal it faces
// away from puts that camera inside the portal's surface, so the first
// thing a visitor sees is the portal from behind.
const (
	// CameraBack and CameraHead are where the app's default camera sits:
	// this far behind the avatar, at this height over its feet.
	CameraBack = 3.5
	CameraHead = 1.6
	// MinSpawnGap is how far in front of a portal a spawn should stand.
	MinSpawnGap = 4.0
)

// defaultPortalSize matches the app's OmiLinkExtension.DEFAULT_SIZE.
var defaultPortalSize = [3]float64{1.6, 2.4, 0.6}

// Spawn is a spawn point's place in the scene, metres, and the way it looks
// (radians about +Y; 0 is towards -Z).
type Spawn struct {
	Pos [3]float64
	Yaw float64
}

// SpawnPortal is a spawn whose arrival camera would sit in a portal.
type SpawnPortal struct {
	Spawn, Portal string
	// Gap is how far the spawn stands from the portal's plane, metres.
	Gap float64
}

type placed struct {
	name  string
	world mat4
	size  [3]float64 // portals: the trigger box
}

// checkSpawns finds spawns whose camera line (head to camera) passes
// through a portal's opening.
func checkSpawns(d *doc, s *Stats) {
	var spawns, portals []placed
	seen := make([]bool, len(d.Nodes))
	var walk func(n, depth int, parent mat4)
	walk = func(n, depth int, parent mat4) {
		if n < 0 || n >= len(d.Nodes) || seen[n] || depth > maxDepth {
			return
		}
		seen[n] = true
		world := parent.mul(local(d, n))
		nd := d.Nodes[n]
		var ex map[string]json.RawMessage
		if len(nd.Extras) > 0 && nd.Extras[0] == '{' {
			_ = json.Unmarshal(nd.Extras, &ex) // lenient: other extras are not ours
		}
		name := nd.Name
		if _, ok := ex["ws:spawn"]; ok || nd.Extensions.Spawn != nil {
			spawns = append(spawns, placed{name: name, world: world})
		}
		if _, ok := ex["ws:link"]; ok || nd.Extensions.Link != nil {
			size := defaultPortalSize
			var v []float64
			if raw, ok := ex["ws:portal_size"]; ok && json.Unmarshal(raw, &v) == nil && len(v) == 3 {
				copy(size[:], v)
			}
			portals = append(portals, placed{name: name, world: world, size: size})
		}
		for _, c := range nd.Children {
			walk(c, depth+1, world)
		}
	}
	for _, n := range sceneRoots(d) {
		walk(n, 0, identity)
	}
	for _, sp := range spawns {
		feet := sp.world.point([3]float64{})
		if s.Spawns == nil {
			s.Spawns = map[string]Spawn{}
		}
		s.Spawns[sp.name] = Spawn{Pos: feet, Yaw: math.Atan2(sp.world[8], sp.world[10])}
		head := sp.world.point([3]float64{0, CameraHead, 0})
		// Spawns look towards their -Z; the camera hangs back along +Z.
		cam := sp.world.point([3]float64{0, CameraHead, CameraBack})
		for _, p := range portals {
			if gap, ok := throughOpening(p, head, cam, feet); ok {
				s.SpawnsInPortals = append(s.SpawnsInPortals, SpawnPortal{Spawn: sp.name, Portal: p.name, Gap: gap})
			}
		}
	}
}

// throughOpening reports whether the segment head-cam crosses portal p's
// plane inside its opening (with a 0.3 m margin), and the spawn's distance
// from the plane.
func throughOpening(p placed, head, cam, feet [3]float64) (float64, bool) {
	a, b, f := toLocal(p.world, head), toLocal(p.world, cam), toLocal(p.world, feet)
	if (a[2] > 0) == (b[2] > 0) {
		return 0, false
	}
	t := a[2] / (a[2] - b[2])
	x, y := a[0]+t*(b[0]-a[0]), a[1]+t*(b[1]-a[1])
	const margin = 0.3
	if math.Abs(x) > p.size[0]/2+margin || y < -margin || y > p.size[1]+margin {
		return 0, false
	}
	return math.Abs(f[2]), true
}

// toLocal maps a world point into a node's frame (rotation and translation;
// a scaled portal is measured in its own units' directions, which is
// enough for this check).
func toLocal(m mat4, p [3]float64) [3]float64 {
	d := [3]float64{p[0] - m[12], p[1] - m[13], p[2] - m[14]}
	var out [3]float64
	for c := 0; c < 3; c++ {
		col := [3]float64{m[c*4], m[c*4+1], m[c*4+2]}
		l := math.Sqrt(col[0]*col[0] + col[1]*col[1] + col[2]*col[2])
		if l == 0 {
			continue
		}
		out[c] = (d[0]*col[0] + d[1]*col[1] + d[2]*col[2]) / l
	}
	return out
}
