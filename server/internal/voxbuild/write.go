package voxbuild

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io/fs"
	"math"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pyjson"
	"github.com/josephlee222/webspace/server/internal/static"
)

// Writing a built space: the triangle and light
// budgets, then scene.glb, space.json, logic.json, logic/nav.json, the set
// models, views.json and the blueprint pictures.

// Budgets.
const (
	ChunkTriMax    = 40_000
	spaceFormat    = "webspace/1"
	sceneFile      = "scene.glb"
	manifestFile   = "space.json"
	viewsFile      = "views.json"
	thumbnailFile  = "thumbnail.png"
	defaultLogicJS = "logic.json"
)

// Result is what Write did: what to print and, with check, the
// committed files that differ from the build.
type Result struct {
	Lines []string
	Stale []string
	// Wrote lists every file written, slash paths inside the folder.
	Wrote []string
}

func (r *Result) printf(format string, a ...any) {
	r.Lines = append(r.Lines, fmt.Sprintf(format, a...))
}

// chunkTriangles is triangles per chunk, in
// chunk order.
func chunkTriangles(m meshed) ([]chunkKey, map[chunkKey]int) {
	keys := m.sortedKeys()
	out := map[chunkKey]int{}
	for _, k := range keys {
		n := 0
		for _, vm := range m[k] {
			n += vm.triangles()
		}
		out[k] = n
	}
	return keys, out
}

type meshBox struct {
	name   string
	lo, hi [3]float64
}

// meshBoxes is each voxel chunk and prop as
// written (props where they start).
func (s *Scene) meshBoxes() []meshBox {
	var boxes []meshBox
	add := func(name string, parts chunkMesh, off [3]float64) {
		lo := [3]float64{math.Inf(1), math.Inf(1), math.Inf(1)}
		hi := [3]float64{math.Inf(-1), math.Inf(-1), math.Inf(-1)}
		any := false
		for _, vm := range parts {
			for _, p := range vm.pos {
				any = true
				for k := range 3 {
					v := p[k] + off[k]
					lo[k], hi[k] = min(lo[k], v), max(hi[k], v)
				}
			}
		}
		if any {
			boxes = append(boxes, meshBox{name, lo, hi})
		}
	}
	for _, l := range s.layers {
		for _, k := range l.mesh.sortedKeys() {
			add(fmt.Sprintf("%s_%d_%d", l.name, k[0], k[1]), l.mesh[k], [3]float64{})
		}
	}
	for _, p := range s.props {
		all := chunkMesh{}
		i := 0
		for _, k := range p.mesh.sortedKeys() {
			for _, vm := range p.mesh[k] {
				all[fmt.Sprint(i)] = vm
				i++
			}
		}
		add(p.name, all, [3]float64{num(p.t[0]), num(p.t[1]), num(p.t[2])})
	}
	return boxes
}

// checkLights says what is wrong with the lights: too many with shadows, or
// too many reaching one mesh.
func checkLights(lights []*Light, boxes []meshBox) []string {
	var problems, shadowed []string
	for _, lt := range lights {
		if lt.Shadow {
			shadowed = append(shadowed, lt.Name)
		}
	}
	if len(shadowed) > contract.MaxShadowedLights {
		problems = append(problems, fmt.Sprintf("%d lights cast shadows (%s); at most %d", len(shadowed),
			strings.Join(shadowed, ", "), contract.MaxShadowedLights))
	}
	for _, b := range boxes {
		for _, kind := range []string{"point", "spot"} {
			n := 0
			for _, lt := range lights {
				if lt.Type == kind && lt.reaches(b.lo, b.hi) {
					n++
				}
			}
			if n > contract.MaxLightsPerMesh {
				problems = append(problems, fmt.Sprintf("mesh %s is reached by %d %s lights (at most %d: phones light "+
					"a mesh with 8): shorten ranges or use fewer lights", b.name, n, kind, contract.MaxLightsPerMesh))
			}
		}
	}
	return problems
}

// triMax is the source's triangle budget (budget.triangles), or def.
func (sp *Space) triMax(def int) int {
	if b, ok := get(sp.Doc, "budget").(*pyjson.Object); ok {
		if t, ok := b.Get("triangles"); ok {
			return int(num(t))
		}
	}
	return def
}

// budgetReport is what a scene's budgets say: lines for the build log and
// the problems that stop it.
type budgetReport struct {
	triangles int
	lights    []*Light
	lines     []string
	problems  []string
}

// report meshes the scene and checks its triangles (in all, a chunk, a
// traffic model) and the lights that reach each mesh.
func (s *Scene) report(triMax int) (*budgetReport, error) {
	if err := s.meshAll(); err != nil {
		return nil, err
	}
	r := &budgetReport{triangles: s.Triangles()}
	problem := func(format string, a ...any) { r.problems = append(r.problems, fmt.Sprintf(format, a...)) }
	if r.triangles < 1 || r.triangles > triMax {
		problem("%d triangles, outside the 1-%d budget", r.triangles, triMax)
	}
	type sized struct {
		name  string
		mesh  meshed
		voxel float64
	}
	var all []sized
	for _, l := range s.layers {
		all = append(all, sized{l.name, l.mesh, l.grid.Voxel})
	}
	for _, p := range s.props {
		all = append(all, sized{p.name, p.mesh, p.grid.Voxel})
	}
	for _, l := range all {
		keys, per := chunkTriangles(l.mesh)
		worst, worstN, total := chunkKey{}, 0, 0
		for _, k := range keys {
			total += per[k]
			if per[k] > worstN {
				worst, worstN = k, per[k]
			}
		}
		if worstN > ChunkTriMax {
			problem("voxel layer %s chunk (%d, %d) has %d triangles, more than %d", l.name, worst[0], worst[1], worstN,
				ChunkTriMax)
		}
		r.lines = append(r.lines, fmt.Sprintf("  %s: %d triangles in %d chunks (largest %d), %s m cubes", l.name, total,
			len(keys), worstN, pyjson.Repr(l.voxel)))
	}
	for _, lm := range s.laneModels() {
		_, per := chunkTriangles(lm.mesh)
		n := 0
		for _, c := range per {
			n += c
		}
		if n < 1 || n > trafficModelTriMax {
			problem("traffic model %s: %d triangles, outside 1-%d (it is drawn once for every car)", lm.name, n,
				trafficModelTriMax)
		}
	}
	var err error
	if r.lights, err = s.allLights(); err != nil {
		return nil, err
	}
	var boxes []meshBox
	if len(r.lights) > 0 {
		boxes = s.meshBoxes()
	}
	r.problems = append(r.problems, checkLights(r.lights, boxes)...)
	if len(r.lights) > 0 {
		glow := 0
		for _, lt := range r.lights {
			if strings.Contains(lt.Name, "_glow_") {
				glow++
			}
		}
		r.lines = append(r.lines, fmt.Sprintf("  lights: %d (%d from glow cubes)", len(r.lights), glow))
	}
	return r, nil
}

// manifest is space.json for the built scene and districts.
func (sp *Space) manifest(glb []byte, built []*builtDistrict, folder string) (*pyjson.Object, error) {
	src, _ := get(sp.Doc, "manifest").(*pyjson.Object)
	if src == nil {
		src = pyjson.NewObject()
	} else {
		src = src.Copy()
	}
	if len(sp.Scene.spawns) > 0 && !src.Has("spawn") {
		src.Set("spawn", sp.Scene.spawns[0].name)
	}
	m := pyjson.NewObject("format", spaceFormat)
	for _, k := range src.Keys() {
		if k == "title" || k == "description" {
			m.Set(k, get(src, k))
		}
	}
	if c, _ := get(sp.Doc, "credits").([]any); len(c) > 0 {
		m.Set("credits", c)
	}
	sum := sha256.Sum256(glb)
	m.Set("scene", pyjson.NewObject("url", sceneFile, "sha256", hex.EncodeToString(sum[:]), "bytes", pyjson.Int(len(glb))))
	if len(built) > 0 {
		if src.Has("chunks") {
			return nil, errf("%s: a space lists its chunks or has districts, not both", sp.Name)
		}
		m.Set("chunks", sp.chunkEntries(built))
	}
	if _, err := os.Stat(filepath.Join(folder, thumbnailFile)); err == nil && !src.Has("thumbnail") {
		m.Set("thumbnail", thumbnailFile)
	}
	if sp.Scene.HasLogic() {
		m.Set("logic", getOr(src, "logic", defaultLogicJS))
	}
	for _, k := range src.Keys() {
		if !m.Has(k) {
			m.Set(k, get(src, k))
		}
	}
	return m, nil
}

// pathName is Path(folder).name ("" for ".").
func pathName(dir string) string {
	c := filepath.Clean(dir)
	if c == "." || c == string(filepath.Separator) {
		return ""
	}
	return filepath.Base(c)
}

// Write checks the budgets and writes the built space into folder (the
// source folder, or another to build into). With check it also reports
// committed files that differ from the build (space.json and logic files)
// and leaves those alone: scene.glb and
// the files that match are still written, so the space can be served.
func (sp *Space) Write(folder string, check bool) (*Result, error) {
	s := sp.Scene
	res := &Result{}
	rep, err := s.report(sp.triMax(contract.DefaultSpaceTriangles))
	if err != nil {
		return nil, err
	}
	if len(rep.problems) > 0 {
		for i, p := range rep.problems {
			rep.problems[i] = s.Name + ": " + p
		}
		return nil, &Error{strings.Join(rep.problems, "\n")}
	}
	res.Lines = append(res.Lines, rep.lines...)
	generator := "webspace voxspace " + sp.Name
	built, err := sp.buildDistricts(generator)
	if err != nil {
		return nil, err
	}
	s.addBuilt(built)
	for _, b := range built {
		res.Lines = append(res.Lines, b.line)
	}
	nav, err := s.NavText()
	if err != nil && sp.navExtra {
		s.nav, nav = nil, nil
	} else if err != nil {
		return nil, errf("%s: %s", s.Name, err)
	}
	glb, err := s.GLB(generator)
	if err != nil {
		return nil, err
	}
	m, err := sp.manifest(glb, built, folder)
	if err != nil {
		return nil, err
	}
	files := map[string][]byte{}
	for k, v := range sp.Files {
		files[k] = v // the pieces' files; the build's own come after and win
	}
	if s.HasLogic() {
		files[get(m, "logic").(string)] = append(pyjson.Indent(s.LogicDocument(), 2), '\n')
	}
	text := append(pyjson.Indent(m, 2), '\n')
	sets, err := s.SetModelGLBs(generator)
	if err != nil {
		return nil, errf("%s: %s", s.Name, err)
	}
	for k, v := range sets {
		files[k] = v
	}
	if nav != nil {
		files[NavFile] = nav
	}
	if err := os.MkdirAll(folder, 0o755); err != nil {
		return nil, err
	}
	if err := res.write(folder, sceneFile, glb); err != nil {
		return nil, err
	}
	if len(built) > 0 {
		if err := res.writeDistricts(sp, folder, built); err != nil {
			return nil, err
		}
	}
	rels := make([]string, 0, len(files))
	for k := range files {
		rels = append(rels, k)
	}
	slices.Sort(rels)
	for _, rel := range rels {
		path := filepath.Join(folder, filepath.FromSlash(rel))
		if check {
			if old, err := os.ReadFile(path); err == nil && !bytes.Equal(old, files[rel]) {
				res.Stale = append(res.Stale, rel) // committed logic files must match the build
				continue
			}
		}
		if err := res.write(folder, rel, files[rel]); err != nil {
			return nil, err
		}
	}
	if !check {
		made, err := Thumbnails(folder, false)
		if err != nil {
			return nil, err
		}
		res.Wrote = append(res.Wrote, made...)
		if len(made) > 0 {
			res.printf("  blueprint pictures: %s", strings.Join(made, ", "))
		}
	}
	if len(s.views) > 0 {
		v := pyjson.NewObject("space", pathName(folder), "views", s.viewsJSON())
		if err := res.write(folder, viewsFile, append(pyjson.Indent(v, 2), '\n')); err != nil {
			return nil, err
		}
	}
	if check {
		if old, err := os.ReadFile(filepath.Join(folder, manifestFile)); err != nil || !bytes.Equal(old, text) {
			res.Stale = append([]string{manifestFile}, res.Stale...)
		}
	} else if err := res.write(folder, manifestFile, text); err != nil {
		return nil, err
	}
	sum := sha256.Sum256(glb)
	res.printf("%s: %d triangles, %d colliders, %d portals, %d bytes, sha256 %s", s.Name, rep.triangles, len(s.colliders),
		len(s.links), len(glb), hex.EncodeToString(sum[:])[:12])
	if s.HasLogic() {
		res.printf("  logic: %d props, %d zones, %d interactables, %d npcs, %d sets (%d models), 0 files",
			len(s.props), len(s.zones), len(s.interactables), len(s.npcs), len(s.sets), len(sets))
	}
	if nav != nil {
		points, links := 0, 0
		if g, err := pyjson.Parse(nav); err == nil {
			points, links = len(get(g.(*pyjson.Object), "points").([]any)), len(get(g.(*pyjson.Object), "links").([]any))
		}
		res.printf("  nav: %d points, %d links (%s)", points, links, NavFile)
	}
	return res, nil
}

func (r *Result) write(folder, rel string, data []byte) error {
	path := filepath.Join(folder, filepath.FromSlash(rel))
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	if err := os.WriteFile(path, data, 0o644); err != nil {
		return err
	}
	r.Wrote = append(r.Wrote, rel)
	return nil
}

// GridFiles are the .vox files the build reads into meshes (layers, props,
// set models and districts): sources, not served (blueprints and canvas starts are
// read by the server and the apps, so they are not in this list).
func (sp *Space) GridFiles() []string {
	out := gridFiles(sp.Doc)
	for _, d := range sp.Districts {
		for _, f := range gridFiles(d.doc) {
			out = append(out, d.folder+"/"+f)
		}
	}
	return out
}

func gridFiles(doc *pyjson.Object) []string {
	var out []string
	for _, key := range []string{"layers", "props"} {
		for _, x := range list(doc, key) {
			out = append(out, get(x.(*pyjson.Object), "file").(string))
		}
	}
	for _, x := range list(doc, "pictures") { // inside scene.glb, not served beside it
		out = append(out, get(x.(*pyjson.Object), "file").(string))
	}
	for _, key := range []string{"sets", "traffic"} {
		for _, x := range list(doc, key) {
			for _, m := range get(x.(*pyjson.Object), "models").([]any) {
				out = append(out, get(m.(*pyjson.Object), "file").(string))
			}
		}
	}
	return out
}

// CopySource copies what a built space serves from its source folder into
// out (wsd build --out): every file wsd serves or reads (canvas starts and
// blueprints included; author files such as voxspace.json, the grid .vox
// files, scripts and READMEs stay behind) but
// earlier build output (scene.glb, space.json, views.json, blueprint
// pictures), keeping folders. Dot files and symlinks are
// skipped. With check, files already in out that differ are left alone and
// listed (slash paths).
func (sp *Space) CopySource(out string, check bool) (stale []string, err error) {
	skip := map[string]bool{"voxspace.json": true, sceneFile: true, manifestFile: true, viewsFile: true}
	for _, f := range sp.GridFiles() {
		skip[filepath.ToSlash(filepath.Clean(filepath.FromSlash(f)))] = true
	}
	srcAbs, err := filepath.Abs(sp.Dir)
	if err != nil {
		return nil, err
	}
	outAbs, err := filepath.Abs(out)
	if err != nil {
		return nil, err
	}
	err = filepath.WalkDir(srcAbs, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(srcAbs, path)
		if rel == "." {
			return nil
		}
		if path == outAbs {
			return filepath.SkipDir // building into a folder inside the source
		}
		if strings.HasPrefix(d.Name(), ".") || d.Name() == "__pycache__" {
			if d.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		slash := filepath.ToSlash(rel)
		if d.IsDir() && slash == BlueprintDir+"/"+ThumbDir {
			return filepath.SkipDir // drawn again by Write
		}
		if d.IsDir() || skip[slash] || !d.Type().IsRegular() ||
			(static.AuthorFile(slash) && !strings.HasSuffix(strings.ToLower(slash), ".vox")) {
			return nil
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		dst := filepath.Join(outAbs, rel)
		if check {
			if old, err := os.ReadFile(dst); err == nil {
				if !bytes.Equal(old, data) {
					stale = append(stale, slash)
				}
				return nil
			}
		}
		if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
			return err
		}
		return os.WriteFile(dst, data, 0o644)
	})
	return stale, err
}
