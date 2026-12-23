package voxbuild

import (
	"slices"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// The logic parts of a scene (zones, interactables, NPCs, prop sets,
// canvases and nav) and logic.json.

// SetModelTriMax caps a set model's triangles.
const SetModelTriMax = 1500 // a set model is drawn once for every item

type interactable struct {
	name   string
	at     []any
	rng    any // nil for none
	prompt string
	nodes  []any
}

type npc struct {
	name     string
	t        []any
	yaw      float64
	settings *pyjson.Object // title, avatar, model, speed, ... as written
}

type setModel struct {
	name string
	grid *Grid
}

type propSet struct {
	name   string
	models []setModel
	entry  *pyjson.Object // positions or grid, then the other settings
}

type canvas struct {
	name                      string
	at, size                  []any
	voxel, yaw                float64
	palette                   any
	initial, builders, prompt string
	rng                       any
}

type view struct {
	name             string
	eye, target, fov any
}

// sceneLogic is what a scene holds for logic.json.
type sceneLogic struct {
	logic         *pyjson.Object // voxspace.json's "logic": things, lights, panes, sounds, ...
	zones         []*pyjson.Object
	interactables []*interactable
	npcs          []*npc
	sets          []*propSet
	canvases      []*canvas
	nav           any // nil, "auto" or a graph object
	views         []*view
}

func rFloats(v []any) []any {
	out := make([]any, len(v))
	for i, x := range v {
		out[i] = pyjson.Float(pyjson.RF(num(x)))
	}
	return out
}

// addLogic fills the logic parts from a checked voxspace document
// (VoxSpaceScene.build, after the panes). sp reads set models' .vox files.
func (sp *Space) addLogic(doc *pyjson.Object) error {
	s := sp.Scene
	for _, x := range list(doc, "views") {
		v := x.(*pyjson.Object)
		s.views = append(s.views, &view{name: get(v, "name").(string), eye: rList(get(v, "eye").([]any)),
			target: rList(get(v, "target").([]any)), fov: pyjson.R(getOr(v, "fov", pyjson.Float(60)))})
	}
	for _, x := range list(doc, "zones") {
		z := x.(*pyjson.Object)
		box := get(z, "box").(*pyjson.Object)
		s.zones = append(s.zones, pyjson.NewObject("name", get(z, "name"), "lo", rFloats(get(box, "lo").([]any)),
			"hi", rFloats(get(box, "hi").([]any)), "round", get(z, "round") == true))
	}
	for _, x := range list(doc, "interactables") {
		it := x.(*pyjson.Object)
		in := &interactable{name: get(it, "name").(string), at: rFloats(get(it, "position").([]any)),
			rng: get(it, "range"), prompt: strOr(getOr(it, "prompt", ""), "")}
		if nodes, ok := get(it, "nodes").([]any); ok {
			in.nodes = nodes
		}
		s.interactables = append(s.interactables, in)
	}
	if l, ok := get(doc, "logic").(*pyjson.Object); ok {
		s.logic = l.Copy()
	} else {
		s.logic = pyjson.NewObject()
	}
	for _, x := range list(doc, "npcs") {
		n := x.(*pyjson.Object)
		settings := pyjson.NewObject()
		for _, k := range n.Keys() {
			if k != "name" && k != "position" && k != "yaw" {
				settings.Set(k, get(n, k))
			}
		}
		s.npcs = append(s.npcs, &npc{name: get(n, "name").(string), t: rFloats(get(n, "position").([]any)),
			yaw: num(getOr(n, "yaw", pyjson.Float(0))), settings: settings})
	}
	s.nav = get(doc, "nav")
	for _, x := range list(doc, "sets") {
		st := x.(*pyjson.Object)
		name := get(st, "name").(string)
		set := &propSet{name: name, entry: pyjson.NewObject()}
		for _, m := range get(st, "models").([]any) {
			mo := m.(*pyjson.Object)
			g, err := sp.grid(mo, "set model")
			if err != nil {
				return err
			}
			set.models = append(set.models, setModel{get(mo, "name").(string), g})
		}
		for _, other := range s.sets {
			if other.name == name {
				return errf("set %s is added twice", name)
			}
		}
		if p, ok := get(st, "positions").([]any); ok {
			if len(p) < 1 || len(p) > contract.MaxSetItems {
				return errf("set %s: 1 to %d items", name, contract.MaxSetItems)
			}
			pts := make([]any, len(p))
			for i, q := range p {
				pts[i] = rFloats(q.([]any))
			}
			set.entry.Set("positions", pts)
		} else {
			g := get(st, "grid").(*pyjson.Object)
			cols, _ := intLike(get(g, "columns"))
			rows, _ := intLike(get(g, "rows"))
			if n := cols * rows; n < 1 || n > contract.MaxSetItems {
				return errf("set %s: 1 to %d items", name, contract.MaxSetItems)
			}
			set.entry.Set("grid", pyjson.NewObject("at", rFloats(get(g, "at").([]any)), "columns", pyjson.Int(cols),
				"rows", pyjson.Int(rows), "step", rFloats(get(g, "step").([]any))))
		}
		for _, k := range contract.SourceSetFields[2:] {
			if v, ok := st.Get(k); ok {
				set.entry.Set(k, v)
			}
		}
		s.sets = append(s.sets, set)
	}
	for _, x := range list(doc, "canvases") {
		c := x.(*pyjson.Object)
		size := get(c, "size").([]any)
		ints := make([]any, len(size))
		for i, v := range size {
			ints[i] = pyjson.Int(int(num(v)))
		}
		s.canvases = append(s.canvases, &canvas{name: get(c, "name").(string), at: rFloats(get(c, "position").([]any)),
			size: ints, voxel: num(get(c, "voxel")), yaw: num(getOr(c, "yaw", pyjson.Float(0))),
			palette: get(c, "palette"), initial: strOr(getOr(c, "initial", ""), ""),
			builders: strOr(getOr(c, "builders", ""), ""), prompt: strOr(getOr(c, "prompt", ""), ""),
			rng: get(c, "range")})
	}
	return nil
}

// HasLogic reports whether the scene writes a logic.json.
func (s *Scene) HasLogic() bool {
	return (s.logic != nil && s.logic.Len() > 0) || len(s.zones) > 0 || len(s.interactables) > 0 ||
		len(s.npcs) > 0 || len(s.sets) > 0 || len(s.canvases) > 0 || s.nav != nil
}

// SetModelFile is where a set model's .glb goes in the space folder.
func SetModelFile(set, model string) string { return "sets/" + set + "/" + model + ".glb" }

func (s *Scene) logicKey(doc *pyjson.Object, key string) {
	if s.logic == nil {
		return
	}
	if v, ok := s.logic.Get(key); ok && pyjson.Truthy(v) {
		doc.Set(key, v)
	}
}

// LogicDocument is logic.json ("webspace-logic/1").
func (s *Scene) LogicDocument() *pyjson.Object {
	doc := pyjson.NewObject("format", "webspace-logic/1")
	s.logicKey(doc, "things")
	s.logicKey(doc, "lights")
	if len(s.zones) > 0 {
		zones := pyjson.NewObject()
		for _, z := range s.zones {
			zone := pyjson.NewObject("box", []any{get(z, "lo"), get(z, "hi")})
			if get(z, "round") == true {
				zone.Set("round", true)
			}
			zones.Set(get(z, "name").(string), zone)
		}
		doc.Set("zones", zones)
	}
	if len(s.interactables) > 0 {
		items := pyjson.NewObject()
		for _, it := range s.interactables {
			e := pyjson.NewObject("at", it.at)
			if it.rng != nil {
				e.Set("range", pyjson.Float(pyjson.RF(num(it.rng))))
			}
			if it.prompt != "" {
				e.Set("prompt", it.prompt)
			}
			if len(it.nodes) > 0 {
				e.Set("nodes", it.nodes)
			}
			items.Set(it.name, e)
		}
		doc.Set("interactables", items)
	}
	for _, k := range []string{"panes", "sounds", "portals"} {
		s.logicKey(doc, k)
	}
	if len(s.npcs) > 0 {
		items := pyjson.NewObject()
		for _, n := range s.npcs {
			e := pyjson.NewObject()
			if v := get(n.settings, "title"); pyjson.Truthy(v) {
				e.Set("name", v)
			}
			for _, k := range []string{"avatar", "model"} {
				if v := get(n.settings, k); pyjson.Truthy(v) {
					e.Set(k, v)
				}
			}
			e.Set("at", n.t)
			if n.yaw != 0 {
				e.Set("yaw", pyjson.Float(pyjson.RF(n.yaw)))
			}
			for _, k := range []string{"speed", "range", "notice"} {
				if v := get(n.settings, k); v != nil {
					e.Set(k, pyjson.Float(pyjson.RF(num(v))))
				}
			}
			if v := get(n.settings, "prompt"); pyjson.Truthy(v) {
				e.Set("prompt", v)
			}
			if v, ok := n.settings.Get("visible"); ok && v == false {
				e.Set("visible", false)
			}
			if pyjson.Truthy(get(n.settings, "look_at_players")) {
				e.Set("look_at_players", true)
			}
			items.Set(n.name, e)
		}
		doc.Set("npcs", items)
	}
	if len(s.sets) > 0 {
		sets := pyjson.NewObject()
		for _, st := range s.sets {
			e := pyjson.NewObject()
			for _, k := range []string{"positions", "grid"} {
				if v, ok := st.entry.Get(k); ok {
					e.Set(k, v)
				}
			}
			models := pyjson.NewObject()
			for _, m := range st.models {
				models.Set(m.name, SetModelFile(st.name, m.name))
			}
			e.Set("models", models)
			for _, k := range contract.SourceSetFields[2:] {
				if v := get(st.entry, k); pyjson.Truthy(v) {
					e.Set(k, v)
				}
			}
			sets.Set(st.name, e)
		}
		doc.Set("sets", sets)
	}
	for _, k := range contract.SourceLogicValues {
		s.logicKey(doc, k)
	}
	if len(s.canvases) > 0 {
		items := pyjson.NewObject()
		for _, c := range s.canvases {
			e := pyjson.NewObject("at", c.at, "size", c.size, "voxel", pyjson.Float(pyjson.RF(c.voxel)))
			if c.yaw != 0 {
				e.Set("yaw", pyjson.Float(pyjson.RF(c.yaw)))
			}
			e.Set("palette", c.palette)
			if c.builders != "" {
				e.Set("builders", c.builders)
			}
			if c.prompt != "" {
				e.Set("prompt", c.prompt)
			}
			if c.rng != nil {
				e.Set("range", c.rng)
			}
			if c.initial != "" {
				e.Set("initial", c.initial)
			}
			items.Set(c.name, e)
		}
		doc.Set("canvases", items)
	}
	if s.nav != nil {
		doc.Set("nav", NavFile)
	}
	return doc
}

// SetModelGLBs is each set model as a small .glb, by its path in the space
// folder.
func (s *Scene) SetModelGLBs(generator string) (map[string][]byte, error) {
	out := map[string][]byte{}
	for _, st := range s.sets {
		for _, m := range st.models {
			model := NewScene(st.name + "_" + m.name)
			model.voxelMaterials = s.voxelMaterials
			model.glowLights = false
			model.layers = []*layer{{name: m.name, grid: m.grid, chunk: 16}}
			if err := model.meshAll(); err != nil {
				return nil, err
			}
			if n := model.Triangles(); n > SetModelTriMax {
				return nil, errf("set %s model %s: %d triangles, more than %d (it is drawn once for every item)",
					st.name, m.name, n, SetModelTriMax)
			}
			glb, err := model.GLB(generator)
			if err != nil {
				return nil, err
			}
			out[SetModelFile(st.name, m.name)] = glb
		}
	}
	return out, nil
}

// NavText is logic/nav.json, or nil without nav.
func (s *Scene) NavText() ([]byte, error) {
	switch nav := s.nav.(type) {
	case nil:
		return nil, nil
	case string: // "auto"
		var starts [][3]float64
		for _, sp := range s.spawns {
			starts = append(starts, [3]float64{num(sp.t[0]), num(sp.t[1]), num(sp.t[2])})
		}
		for _, n := range s.npcs {
			starts = append(starts, [3]float64{num(n.t[0]), num(n.t[1]), num(n.t[2])})
		}
		world := &Scene{colliders: slices.Concat(s.colliders, s.farColliders), hulls: slices.Concat(s.hulls, s.farHulls)}
		g, err := world.navGenerate(starts)
		if err != nil {
			return nil, err
		}
		return g.Text(), nil
	case *pyjson.Object:
		return navGiven(nav).Text(), nil
	}
	return nil, errf("nav must be \"auto\" or a graph")
}

// Views are the cameras for build.py shots (views.json).
func (s *Scene) viewsJSON() []any {
	out := make([]any, len(s.views))
	for i, v := range s.views {
		out[i] = pyjson.NewObject("name", v.name, "eye", v.eye, "target", v.target, "fov", v.fov)
	}
	return out
}
