package voxbuild

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pieces"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Space is a loaded and built source: its document and its scene.
type Space struct {
	Dir   string
	Name  string         // the folder's name
	Doc   *pyjson.Object // the source with its pieces expanded
	Scene *Scene
	// Models are the pieces' generated .vox files, read instead of the
	// folder's; Files are what the pieces add to the build (pane
	// documents, sounds, logic/pieces.json).
	Models map[string][]byte
	Files  map[string][]byte
	// Districts are the parts streamed on their own, loaded and checked;
	// Write builds them.
	Districts []*District
	// AutoColliders is how many collider boxes were made from voxels.
	AutoColliders int
	navExtra      bool // nobody asked for the nav graph: build without one if it can't be made
}

// FolderName is the source folder's own name, which names
// the scene.
func FolderName(dir string) string {
	abs, err := filepath.Abs(dir)
	if err != nil {
		return filepath.Base(dir)
	}
	if real, err := filepath.EvalSymlinks(abs); err == nil {
		abs = real
	}
	return filepath.Base(abs)
}

// Build loads dir/voxspace.json and fills its scene
// (voxspace.VoxSpaceScene.build) with everything scene.glb holds.
func Build(dir string) (*Space, error) {
	src, err := Load(dir)
	if err != nil {
		return nil, err
	}
	doc, exp, err := expand(dir, src)
	if err != nil {
		return nil, err
	}
	sp := &Space{Dir: dir, Name: FolderName(dir), Doc: doc, Models: exp.Models, Files: exp.Files}
	if err := sp.fill(); err != nil {
		return nil, err
	}
	if src.Has("game") && sp.Scene.nav == nil {
		// Stand-in players find their way with it (Try a round).
		sp.Scene.nav, sp.navExtra = "auto", true
	}
	if err := sp.loadDistricts(); err != nil {
		return nil, err
	}
	return sp, nil
}

// fill makes the scene from the checked document.
func (sp *Space) fill() error {
	doc := sp.Doc
	s := NewScene(sp.Name)
	sp.Scene = s
	if m, ok := get(doc, "materials").(*pyjson.Object); ok {
		s.voxelMaterials = m
	}
	s.edges = strOr(getOr(doc, "edges", "wall"), "wall")
	for _, x := range get(doc, "layers").([]any) {
		l := x.(*pyjson.Object)
		g, err := sp.grid(l, "layer")
		if err != nil {
			return err
		}
		name := get(l, "name").(string)
		from, until := get(l, "visible_from"), get(l, "visible_until")
		if from != nil && until != nil && num(until) <= num(from) {
			return errf("%s: visible_until must be greater than visible_from", name)
		}
		chunk := 16.0
		if c, ok := l.Get("chunk"); ok {
			chunk = num(c)
		}
		s.layers = append(s.layers, &layer{name: name, grid: g, from: from, until: until, chunk: chunk})
		if getOr(l, "collide", "auto") == "auto" {
			n, err := s.addAutoColliders(name, g, [3]float64{})
			if err != nil {
				return err
			}
			sp.AutoColliders += n
		}
	}
	for _, x := range list(doc, "lights") {
		lt := x.(*pyjson.Object)
		pos := get(lt, "position").([]any)
		src := pyjson.NewObject("name", get(lt, "name"), "position", rList(pos))
		for _, k := range lt.Keys() {
			if k != "name" && k != "position" {
				src.Set(k, get(lt, k))
			}
		}
		checked, err := checkLight(src, "light "+get(lt, "name").(string))
		if err != nil {
			return err
		}
		s.lights = append(s.lights, checked)
	}
	for _, x := range list(doc, "colliders") {
		c := x.(*pyjson.Object)
		name := get(c, "name").(string)
		yaw := getOr(c, "yaw", pyjson.Float(0))
		switch {
		case c.Has("box"):
			b := get(c, "box").(*pyjson.Object)
			s.colBox(name, get(b, "center").([]any), get(b, "size").([]any), yaw)
		case c.Has("cylinder"):
			cy := get(c, "cylinder").(*pyjson.Object)
			s.colCyl(name, get(cy, "base").([]any), get(cy, "radius"), get(cy, "height"))
		case c.Has("sphere"):
			sph := get(c, "sphere").(*pyjson.Object)
			s.colSphere(name, get(sph, "center").([]any), get(sph, "radius"))
		default:
			h := get(c, "hull").(*pyjson.Object)
			var pts [][]any
			for _, p := range get(h, "points").([]any) {
				pts = append(pts, p.([]any))
			}
			s.colHull(name, get(h, "center").([]any), pts, yaw)
		}
	}
	for _, x := range list(doc, "spawns") {
		o := x.(*pyjson.Object)
		s.spawns = append(s.spawns, &spawn{name: get(o, "name").(string), title: strOr(getOr(o, "title", ""), ""),
			t: get(o, "position").([]any), yaw: getOr(o, "yaw", pyjson.Float(0))})
	}
	for _, x := range list(doc, "seats") {
		o := x.(*pyjson.Object)
		h, _ := pyjson.Number(getOr(o, "height", pyjson.Float(contract.DefaultSeatHeight)))
		s.seats = append(s.seats, &seat{name: get(o, "name").(string), t: get(o, "position").([]any),
			yaw: getOr(o, "yaw", pyjson.Float(0)), height: h})
	}
	for _, x := range list(doc, "portals") {
		o := x.(*pyjson.Object)
		ln := &link{name: get(o, "name").(string), uri: get(o, "uri").(string), t: get(o, "position").([]any),
			yaw: getOr(o, "yaw", pyjson.Float(0)), title: strOr(getOr(o, "title", ""), "")}
		if sz, ok := get(o, "size").([]any); ok {
			ln.size = sz
		}
		if st, ok := get(o, "style").(*pyjson.Object); ok && st.Len() > 0 {
			ln.style = st.Copy()
		}
		s.links = append(s.links, ln)
	}
	propNames := map[string]bool{}
	for _, x := range list(doc, "props") {
		o := x.(*pyjson.Object)
		g, err := sp.grid(o, "prop")
		if err != nil {
			return err
		}
		name := get(o, "name").(string)
		if propNames[name] {
			return errf("prop %s is added twice", name)
		}
		propNames[name] = true
		pos := getOr(o, "position", []any{pyjson.Int(0), pyjson.Int(0), pyjson.Int(0)}).([]any)
		yaw := num(getOr(o, "yaw", pyjson.Float(0)))
		collide := getOr(o, "collide", "none")
		if collide != "auto" && collide != "none" || (collide == "auto" && yaw != 0) {
			return errf("prop %s: collide is \"auto\" or \"none\", and \"auto\" needs yaw 0", name)
		}
		if collide == "auto" {
			if _, err := s.addAutoColliders(name, g, [3]float64{num(pos[0]), num(pos[1]), num(pos[2])}); err != nil {
				return err
			}
		}
		t := floats(pyjson.RF(num(pos[0])), pyjson.RF(num(pos[1])), pyjson.RF(num(pos[2])))
		s.props = append(s.props, &prop{name: name, grid: g, t: t, yaw: yaw})
	}
	if err := sp.addPictures(doc); err != nil {
		return err
	}
	for _, x := range list(doc, "panes") {
		o := x.(*pyjson.Object)
		pos := get(o, "position").([]any)
		size := get(o, "size").([]any)
		w, h := num(size[0]), num(size[1])
		s.panes = append(s.panes, &pane{name: get(o, "name").(string),
			t:   floats(pyjson.RF(num(pos[0])), pyjson.RF(num(pos[1])), pyjson.RF(num(pos[2]))),
			yaw: num(getOr(o, "yaw", pyjson.Float(0))), pitch: num(getOr(o, "pitch", pyjson.Float(0))),
			size: floats(pyjson.RF(w), pyjson.RF(h))})
	}
	if err := sp.addLogic(doc); err != nil {
		return err
	}
	for _, x := range list(doc, "canvases") {
		o := x.(*pyjson.Object)
		if ini, ok := get(o, "initial").(string); ok && ini != "" {
			if _, err := os.Stat(filepath.Join(sp.Dir, filepath.FromSlash(ini))); err != nil {
				return errf("canvas %s: %s not found", get(o, "name"), ini)
			}
		}
	}
	if err := sp.addTraffic(doc); err != nil {
		return err
	}
	return nil
}

func list(doc *pyjson.Object, key string) []any {
	l, _ := get(doc, key).([]any)
	return l
}

func strOr(v any, def string) string {
	if s, ok := v.(string); ok {
		return s
	}
	return def
}

// grid reads a layer, prop or set model's .vox file (VoxSpaceScene._grid).
func (sp *Space) grid(entry *pyjson.Object, kind string) (*Grid, error) {
	file := get(entry, "file").(string)
	data, ok := sp.Models[file]
	var err error
	if !ok {
		data, err = os.ReadFile(filepath.Join(sp.Dir, filepath.FromSlash(file)))
	}
	if errors.Is(err, os.ErrNotExist) {
		return nil, errf("%s %s: %s not found", kind, get(entry, "name"), file)
	} else if err != nil {
		return nil, err
	}
	b := get(entry, "bounds").(*pyjson.Object)
	lo := get(b, "lo").([]any)
	origin := getOr(entry, "origin", []any{pyjson.Int(0), pyjson.Int(0), pyjson.Int(0)}).([]any)
	mats, _ := getOr(entry, "materials", pyjson.NewObject()).(*pyjson.Object)
	g, err := voxToGrid(data, num(get(entry, "voxel")), [3]float64{num(lo[0]), num(lo[1]), num(lo[2])},
		get(b, "hi").([]any), [3]float64{num(origin[0]), num(origin[1]), num(origin[2])}, mats, file)
	var ve *voxErr
	if errors.As(err, &ve) {
		return nil, errf("%s: %s", file, ve.msg)
	}
	return g, err
}

// SceneGLB is scene.glb for a built space.
func (sp *Space) SceneGLB() ([]byte, error) {
	return sp.Scene.GLB(fmt.Sprintf("webspace voxspace %s", sp.Name))
}

// expand expands the source's pieces (internal/pieces) and checks the result again, so a piece's entries meet
// every rule the source's own entries do.
func expand(dir string, src *pyjson.Object) (*pyjson.Object, *pieces.Expansion, error) {
	lib, err := pieces.Default()
	if err != nil {
		return nil, nil, err
	}
	exp, err := lib.Expand(src, os.DirFS(dir))
	if err != nil {
		return nil, nil, errf("%s", err.Error())
	}
	if src.Has("pieces") {
		// Pieces are written for this kit's version, whatever the source's
		// own is (9 or later, or it could not have pieces).
		exp.Doc.Set("version", pyjson.Int(Version))
	}
	doc, err := Check(exp.Doc)
	if err != nil {
		if src.Has("pieces") && pyjson.Truthy(get(src, "pieces")) {
			return nil, nil, errf("%s (made by the pieces)", err.Error())
		}
		return nil, nil, err
	}
	return doc, exp, nil
}
