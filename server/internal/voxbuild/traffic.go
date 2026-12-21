package voxbuild

import (
	"fmt"
	"regexp"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Traffic lanes (0.4.0 M24-B, spacegen.traffic / voxspace traffic[]):
// small voxel models the app moves along a path from the shared clock.
// Each model is drawn once per car, so it stays small; a lane's models sit
// under a node carrying these extras.
const (
	trafficExtra       = "ws:traffic"
	trafficModelTriMax = 800
	trafficMaxPoints   = 64
	trafficMaxCount    = 256
	trafficMaxModels   = 4
	trafficMaxLanes    = 64
	trafficSpeedMin    = 0.5
	trafficSpeedMax    = 80.0
	trafficChunk       = 64.0 // one mesh per model
	trafficHide        = 0.01 // older apps show a lane's models only this close
)

var (
	trafficKeys = []string{"name", "path", "speed", "count", "loop", "models"}
	reLaneName  = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}$`)
)

type laneModel struct {
	name string // traffic_<lane>_<model>
	grid *Grid
	mesh meshed
}

type lane struct {
	name   string
	path   []any // [[x, y, z] Floats]
	loop   bool
	speed  float64
	count  int
	models []*laneModel
}

// trafficProblem is spacegen.traffic_problem: what is wrong with a lane,
// or "".
func trafficProblem(name, path, speed, count, loop any, models int) string {
	if s, ok := name.(string); !ok || !reLaneName.MatchString(s) {
		return "name is letters, digits, _ or -"
	}
	pts, ok := path.([]any)
	pathMsg := fmt.Sprintf("path lists 2 to %d points [x, y, z]", trafficMaxPoints)
	if !ok || len(pts) < 2 || len(pts) > trafficMaxPoints {
		return pathMsg
	}
	rounded := make([][3]float64, len(pts))
	for i, p := range pts {
		l, ok := p.([]any)
		if !ok || len(l) != 3 {
			return pathMsg
		}
		for k, v := range l {
			f, ok := pyjson.Number(v)
			if !ok {
				return pathMsg
			}
			rounded[i][k] = pyjson.RF(f)
		}
	}
	lp, isBool := loop.(bool)
	for i := 0; i+1 < len(rounded); i++ {
		if rounded[i] == rounded[i+1] {
			return "two path points in a row are the same"
		}
	}
	if isBool && lp && rounded[0] == rounded[len(rounded)-1] {
		return "two path points in a row are the same"
	}
	if f, ok := pyjson.Number(speed); !ok || f < trafficSpeedMin || f > trafficSpeedMax {
		return "speed is 0.5 to 80 m/s" // trafficSpeedMin, trafficSpeedMax as Python's :g writes them
	}
	if n, ok := count.(pyjson.Int); !ok || n < 1 || n > trafficMaxCount {
		return fmt.Sprintf("count is a whole number, 1 to %d", trafficMaxCount)
	}
	if !isBool {
		return "loop is true or false"
	}
	if models < 1 || models > trafficMaxModels {
		return fmt.Sprintf("1 to %d models", trafficMaxModels)
	}
	return ""
}

// checkTraffic is voxspace._check_traffic (version 9).
func checkTraffic(doc *pyjson.Object, version int) error {
	lanes, ok := getOr(doc, "traffic", []any{}).([]any)
	if ok && len(lanes) > 0 && version < 9 {
		return errf("traffic needs %s version 9", Source)
	}
	if !ok || len(lanes) > trafficMaxLanes {
		return errf("traffic must be a list of at most %d lanes", trafficMaxLanes)
	}
	names := map[string]bool{}
	for i, x := range lanes {
		w := fmt.Sprintf("traffic[%d]", i)
		t, ok := x.(*pyjson.Object)
		if !ok {
			return errf("%s must be an object", w)
		}
		if unknown := sortedUnknown(t, trafficKeys); len(unknown) > 0 {
			return errf("%s: unknown key %s", w, pyjson.ReprString(unknown[0]))
		}
		models, ok := get(t, "models").([]any)
		if !ok {
			return errf("%s.models lists the lane's models, each a .vox like a prop's", w)
		}
		if p := trafficProblem(get(t, "name"), get(t, "path"), get(t, "speed"), get(t, "count"),
			getOr(t, "loop", true), len(models)); p != "" {
			return errf("%s: %s", w, p)
		}
		name := get(t, "name").(string)
		if names[name] {
			return errf("%s.name %s is used twice", w, pyjson.ReprString(name))
		}
		names[name] = true
		seen := map[string]bool{}
		for j, m := range models {
			mw := fmt.Sprintf("%s.models[%d]", w, j)
			if err := checkGridEntry(m, mw, seen, version, "traffic/"+name); err != nil {
				return err
			}
			if getOr(m.(*pyjson.Object), "collide", "none") != "none" {
				return errf("%s: traffic never collides", mw)
			}
		}
	}
	return nil
}

// addTraffic is VoxSpaceScene.build's traffic loop (SpaceScene.traffic).
func (sp *Space) addTraffic(doc *pyjson.Object) error {
	s := sp.Scene
	for _, x := range list(doc, "traffic") {
		o := x.(*pyjson.Object)
		name := get(o, "name").(string)
		for _, l := range s.lanes {
			if l.name == name {
				return errf("traffic %s: a lane name is used once", pyjson.ReprString(name))
			}
		}
		models := list(o, "models")
		if p := trafficProblem(name, get(o, "path"), get(o, "speed"), get(o, "count"), getOr(o, "loop", true),
			len(models)); p != "" {
			return errf("traffic %s: %s", name, p)
		}
		ln := &lane{name: name, loop: getOr(o, "loop", true).(bool), speed: num(get(o, "speed")),
			count: int(get(o, "count").(pyjson.Int))}
		for _, p := range list(o, "path") {
			q := p.([]any)
			ln.path = append(ln.path, floats(pyjson.RF(num(q[0])), pyjson.RF(num(q[1])), pyjson.RF(num(q[2]))))
		}
		for _, m := range models {
			mo := m.(*pyjson.Object)
			g, err := sp.grid(mo, "traffic model")
			if err != nil {
				return err
			}
			ln.models = append(ln.models, &laneModel{name: "traffic_" + name + "_" + get(mo, "name").(string), grid: g})
		}
		s.lanes = append(s.lanes, ln)
	}
	return nil
}

// laneNodes writes a lane's node: its models (hidden from older apps) and
// the ws:traffic extras (spacegen to_glb).
func (s *Scene) laneNodes(addNode func(*pyjson.Object) pyjson.Int, voxelChildren func(string, meshed) []any) []any {
	var roots []any
	for _, ln := range s.lanes {
		var models []any
		for _, m := range ln.models {
			node := pyjson.NewObject("name", m.name, "extras", pyjson.NewObject("ws:visible_until",
				pyjson.Float(trafficHide)))
			if children := voxelChildren(m.name, m.mesh); len(children) > 0 {
				node.Set("children", children)
			}
			models = append(models, addNode(node))
		}
		roots = append(roots, addNode(pyjson.NewObject("name", "traffic_"+ln.name, "children", models,
			"extras", pyjson.NewObject(trafficExtra, pyjson.NewObject("path", ln.path, "loop", ln.loop,
				"speed", pyjson.Float(pyjson.RF(ln.speed)), "count", pyjson.Int(ln.count))))))
	}
	return roots
}

// laneModels lists every lane's models, in order.
func (s *Scene) laneModels() []*laneModel {
	var out []*laneModel
	for _, ln := range s.lanes {
		out = append(out, ln.models...)
	}
	return out
}
