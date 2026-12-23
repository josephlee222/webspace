// Package voxbuild builds voxel space sources (voxspace.json and .vox
// layers, docs/voxel-spaces.md) into the files wsd serves. It is the only
// builder: `wsd build` runs it, the creator service builds uploads with it,
// and the sample generators (tools/gltfgen) write sources for it.
//
// Load reads and checks a source; Build fills a Scene from it, whose GLB is
// scene.glb.
//
// The same source gives the same bytes on every machine: testdata/*/expected
// holds small sources to it on x64 and arm64. So every product that is then
// added is rounded first (an explicit float64 conversion), or some CPUs would
// fuse the two into one multiply-add with other last bits (`python
// tools/build.py rounding` looks for it), and numbers are written by pyjson.
package voxbuild

import (
	"fmt"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strings"
	"unicode/utf8"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pieces"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Source format.
const (
	Format  = "webspace-voxspace"
	Version = 10
	Source  = "voxspace.json"
)

// Error is a source that cannot be built; the message says what to fix.
type Error struct{ msg string }

func (e *Error) Error() string { return e.msg }

func errf(format string, a ...any) error { return &Error{fmt.Sprintf(format, a...)} }

var (
	keys = []string{"format", "version", "manifest", "budget", "materials", "layers", "lights", "colliders",
		"spawns", "portals", "views", "props", "zones", "interactables", "logic", "panes", "npcs", "nav", "sets",
		"edges", "canvases",
		"pieces", "editor", "districts", "traffic", "seats", "game", "pictures", "credits"}
	edgesValues   = []string{"wall", "open"}
	hudKeys       = []string{"icon", "label", "value", "timer", "if"}
	glowLightKeys = []string{"color", "energy", "range", "flicker", "pulse", "night_only"}

	reName      = regexp.MustCompile(`^[A-Za-z0-9_.+-]{1,64}$`)
	reLogicName = regexp.MustCompile(`^` + contract.NamePattern + `$`)
	reColour    = regexp.MustCompile(`^` + contract.ColourPattern + `$`)
	reMinApp    = regexp.MustCompile(`^` + contract.VersionPattern + `$`)
	reAvatar    = regexp.MustCompile(`^` + contract.AvatarPattern + `$`)
	reFileChars = regexp.MustCompile(`^[A-Za-z0-9_./-]+$`)
)

// Load reads and checks dir/voxspace.json.
func Load(dir string) (*pyjson.Object, error) {
	p := filepath.Join(dir, Source)
	data, err := os.ReadFile(p)
	if os.IsNotExist(err) {
		return nil, errf("%s: not found (make one with: python tools/build.py new-space %s)", p, dir)
	} else if err != nil {
		return nil, err
	}
	v, err := pyjson.Parse(data)
	if err != nil {
		return nil, errf("%s: not valid JSON (%v)", p, err)
	}
	doc, err := Check(v)
	if err != nil {
		return nil, err
	}
	lib, err := pieces.Default()
	if err != nil {
		return nil, err
	}
	if err := lib.Check(doc); err != nil {
		return nil, errf("%s", err.Error())
	}
	return doc, nil
}

func isNum(v any) bool { _, ok := pyjson.Number(v); return ok }

func vec(v any, where string, n int) ([]float64, error) {
	l, ok := v.([]any)
	if !ok || len(l) != n {
		return nil, errf("%s must be a list of %d numbers", where, n)
	}
	out := make([]float64, n)
	for i, x := range l {
		f, ok := pyjson.Number(x)
		if !ok {
			return nil, errf("%s must be a list of %d numbers", where, n)
		}
		out[i] = f
	}
	return out, nil
}

func numCheck(v any, where string, positive bool) (float64, error) {
	f, ok := pyjson.Number(v)
	if !ok || (positive && f <= 0) {
		p := ""
		if positive {
			p = "positive "
		}
		return 0, errf("%s must be a %snumber", where, p)
	}
	return f, nil
}

func nameCheck(v any, where string) (string, error) {
	s, ok := v.(string)
	if !ok || !reName.MatchString(s) {
		return "", errf("%s must be 1-64 letters, digits, _ . + or -", where)
	}
	return s, nil
}

func strCheck(v any, where string) (string, error) {
	s, ok := v.(string)
	if !ok {
		return "", errf("%s must be text", where)
	}
	return s, nil
}

func logicName(v any, where string) (string, error) {
	s, ok := v.(string)
	if !ok || !reLogicName.MatchString(s) {
		return "", errf("%s must be letters, digits and _, starting with a letter or _, at most 32 long", where)
	}
	return s, nil
}

func get(o *pyjson.Object, k string) any { v, _ := o.Get(k); return v }

func sortedUnknown(o *pyjson.Object, known ...[]string) []string {
	var out []string
	for _, k := range o.Keys() {
		found := false
		for _, set := range known {
			found = found || slices.Contains(set, k)
		}
		if !found {
			out = append(out, k)
		}
	}
	sort.Strings(out)
	return out
}

func objList(v any) ([]any, bool) {
	l, ok := v.([]any)
	return l, ok
}

// materialEntry is (colour number, extras) of
// a layer material entry.
func materialEntry(entry any, kind, where string, version int) (int, colourExtras, error) {
	var ex colourExtras
	if n, ok := entry.(pyjson.Int); ok {
		if n < 1 || n > contract.MaxVoxColours {
			return 0, ex, errf("%s must be a colour number 1-255", where)
		}
		return int(n), ex, nil
	}
	o, ok := entry.(*pyjson.Object)
	if !ok || version < 2 {
		msg := where + " must be a colour number 1-255"
		if version < 2 {
			msg += fmt.Sprintf(" (objects need %s version 2)", Source)
		}
		return 0, ex, &Error{msg}
	}
	idx, ok := get(o, "index").(pyjson.Int)
	if !ok || idx < 1 || idx > contract.MaxVoxColours {
		return 0, ex, errf("%s.index must be a colour number 1-255", where)
	}
	allowed := []string{"index", "flow"}
	if kind != "water" {
		allowed = append([]string{"index", "light"}, neonKeys...)
	}
	if extra := sortedUnknown(o, allowed); len(extra) > 0 {
		a := slices.Clone(allowed)
		sort.Strings(a)
		return 0, ex, errf("%s: %s entries take %s, not %s", where, kind, strList(a), strList(extra))
	}
	neon := pyjson.NewObject()
	for _, k := range neonKeys {
		if v, ok := o.Get(k); ok {
			neon.Set(k, v)
		}
	}
	if neon.Len() > 0 {
		if version < 9 {
			return 0, ex, errf("%s: neon (%s) needs %s version 9", where, strings.Join(neon.Keys(), ", "), Source)
		}
		n, err := checkNeon(neon, where)
		if err != nil {
			return 0, ex, err
		}
		ex.neon = n
	}
	if f, ok := o.Get("flow"); ok {
		l, isList := f.([]any)
		good := isList && len(l) == 2
		for _, v := range l {
			x, isN := pyjson.Number(v)
			good = good && isN && x >= -20 && x <= 20
		}
		if !good {
			return 0, ex, errf("%s.flow must be [x, z] in metres a second (-20 to 20)", where)
		}
		ex.flow = &[2]float64{num(l[0]), num(l[1])}
	}
	if lt, ok := o.Get("light"); ok {
		if lt == true {
			lt = pyjson.NewObject()
		}
		lo, isObj := lt.(*pyjson.Object)
		if !isObj || len(sortedUnknown(lo, glowLightKeys)) > 0 {
			return 0, ex, errf("%s.light must be true or an object of %s", where, strings.Join(glowLightKeys, ", "))
		}
		probe := pyjson.NewObject("name", "glow", "position", []any{pyjson.Int(0), pyjson.Int(0), pyjson.Int(0)})
		for _, k := range lo.Keys() {
			probe.Set(k, get(lo, k))
		}
		if _, err := checkLight(probe, where+".light"); err != nil {
			return 0, ex, err
		}
		ex.light = lo.Copy()
	}
	return int(idx), ex, nil
}

// strList writes a list of names for a message: ['a', 'b'].
func strList(s []string) string {
	parts := make([]string, len(s))
	for i, x := range s {
		parts[i] = pyjson.ReprString(x)
	}
	return "[" + strings.Join(parts, ", ") + "]"
}

// Check validates a parsed voxspace.json, naming the
// field to fix.
func Check(v any) (*pyjson.Object, error) {
	doc, ok := v.(*pyjson.Object)
	if !ok {
		return nil, errf("%s must hold a JSON object", Source)
	}
	if get(doc, "format") != Format {
		return nil, errf("%s: format must be \"%s\"", Source, Format)
	}
	version, ok := docVersion(doc)
	if !ok {
		return nil, errf("%s: version %s is not supported (this kit reads 1 to %d)", Source,
			pyjson.ReprValue(get(doc, "version")), Version)
	}
	if unknown := sortedUnknown(doc, keys); len(unknown) > 0 && version >= 4 {
		return nil, errf("%s: unknown key %s (made by a newer kit? this one writes version %d)", Source,
			pyjson.ReprString(unknown[0]), Version)
	}
	if e, ok := doc.Get("edges"); ok && (version < 8 || !slices.Contains(edgesValues, strOf(e))) {
		return nil, errf("edges must be \"wall\" or \"open\" (needs %s version 8)", Source)
	}
	man := getOr(doc, "manifest", pyjson.NewObject())
	if m, ok := man.(*pyjson.Object); !ok || m.Has("scene") || m.Has("format") {
		return nil, errf("manifest must be an object of space.json fields, without format or scene")
	}
	budget, ok := getOr(doc, "budget", pyjson.NewObject()).(*pyjson.Object)
	if !ok {
		return nil, errf("budget must be an object")
	}
	if t, ok := budget.Get("triangles"); ok {
		if _, err := numCheck(t, "budget.triangles", true); err != nil {
			return nil, err
		}
	}
	if m, ok := doc.Get("materials"); ok {
		if _, isObj := m.(*pyjson.Object); !isObj {
			return nil, errf("materials must be an object of material settings")
		}
	}
	layers, ok := get(doc, "layers").([]any)
	if !ok || len(layers) == 0 {
		return nil, errf("layers must list at least one layer")
	}
	seen := map[string]bool{}
	for i, l := range layers {
		w := fmt.Sprintf("layers[%d]", i)
		if err := checkGridEntry(l, w, seen, version, "voxels"); err != nil {
			return nil, err
		}
		lo := l.(*pyjson.Object)
		for _, k := range []string{"visible_from", "visible_until", "chunk"} {
			if x, ok := lo.Get(k); ok {
				if _, err := numCheck(x, w+"."+k, k == "chunk"); err != nil {
					return nil, err
				}
			}
		}
	}
	if err := checkLogic(doc, version, seen); err != nil {
		return nil, err
	}
	if err := checkPictures(doc, version, seen); err != nil {
		return nil, err
	}
	if err := checkCredits(doc, version); err != nil {
		return nil, err
	}
	if err := checkCanvases(doc, version); err != nil {
		return nil, err
	}
	if err := checkDistricts(doc, version); err != nil {
		return nil, err
	}
	if err := checkTraffic(doc, version); err != nil {
		return nil, err
	}
	for _, key := range []string{"pieces", "editor"} {
		if doc.Has(key) && version < 9 {
			return nil, errf("%s needs %s version 9", key, Source)
		}
	}
	if doc.Has("game") && version < 10 {
		return nil, errf("game needs %s version 10", Source)
	}
	if e, ok := doc.Get("editor"); ok {
		if _, isObj := e.(*pyjson.Object); !isObj {
			return nil, errf("editor must be an object (the in-app editor's own settings)")
		}
	}
	lights := getOr(doc, "lights", []any{})
	if pyjson.Truthy(lights) && version < 2 {
		return nil, errf("lights needs %s version 2", Source)
	}
	ll, ok := lights.([]any)
	if !ok {
		return nil, errf("lights must be a list")
	}
	seenLights := map[string]bool{}
	for i, x := range ll {
		lt, ok := x.(*pyjson.Object)
		if !ok {
			return nil, errf("lights[%d] must be an object", i)
		}
		checked, err := checkLight(lt, fmt.Sprintf("lights[%d]", i))
		if err != nil {
			return nil, err
		}
		if seenLights[checked.Name] {
			return nil, errf("lights[%d].name %s is used twice", i, pyjson.ReprString(checked.Name))
		}
		seenLights[checked.Name] = true
	}
	if doc.Has("seats") && version < 9 {
		return nil, errf("seats needs %s version 9", Source)
	}
	for _, kind := range []string{"colliders", "spawns", "portals", "views", "seats"} {
		items, ok := getOr(doc, kind, []any{}).([]any)
		if !ok {
			return nil, errf("%s must be a list", kind)
		}
		names := map[string]bool{}
		for i, x := range items {
			w := fmt.Sprintf("%s[%d]", kind, i)
			item, ok := x.(*pyjson.Object)
			if !ok {
				return nil, errf("%s must be an object", w)
			}
			name, err := nameCheck(get(item, "name"), w+".name")
			if err != nil {
				return nil, err
			}
			if names[name] {
				return nil, errf("%s.name %s is used twice", w, pyjson.ReprString(name))
			}
			names[name] = true
			if y, ok := item.Get("yaw"); ok {
				if _, err := numCheck(y, w+".yaw", false); err != nil {
					return nil, err
				}
			}
			if err := checkPlaced(kind, item, w, version); err != nil {
				return nil, err
			}
		}
	}
	return doc, nil
}

func strOf(v any) string { s, _ := v.(string); return s }

// docVersion is the file's version when it is one we read (9.0 and true
// count as numbers).
func docVersion(doc *pyjson.Object) (int, bool) {
	v := get(doc, "version")
	if b, ok := v.(bool); ok {
		if b {
			return 1, true
		}
		return 0, false
	}
	f, ok := pyjson.Number(v)
	if !ok || f != float64(int(f)) || f < 1 || f > Version {
		return 0, false
	}
	return int(f), true
}

func checkPlaced(kind string, item *pyjson.Object, w string, version int) error {
	switch kind {
	case "colliders":
		var shapes []string
		for _, s := range []string{"box", "cylinder", "sphere", "hull"} {
			if item.Has(s) {
				shapes = append(shapes, s)
			}
		}
		if len(shapes) != 1 {
			return errf("%s needs exactly one of box, cylinder, sphere or hull", w)
		}
		s, ok := get(item, shapes[0]).(*pyjson.Object)
		if !ok {
			return errf("%s.%s must be an object", w, shapes[0])
		}
		switch shapes[0] {
		case "box":
			if _, err := vec(get(s, "center"), w+".box.center", 3); err != nil {
				return err
			}
			if _, err := vec(get(s, "size"), w+".box.size", 3); err != nil {
				return err
			}
		case "cylinder":
			if _, err := vec(get(s, "base"), w+".cylinder.base", 3); err != nil {
				return err
			}
			if _, err := numCheck(get(s, "radius"), w+".cylinder.radius", true); err != nil {
				return err
			}
			if _, err := numCheck(get(s, "height"), w+".cylinder.height", true); err != nil {
				return err
			}
		case "sphere":
			if _, err := vec(get(s, "center"), w+".sphere.center", 3); err != nil {
				return err
			}
			if _, err := numCheck(get(s, "radius"), w+".sphere.radius", true); err != nil {
				return err
			}
		default:
			if _, err := vec(get(s, "center"), w+".hull.center", 3); err != nil {
				return err
			}
			pts, ok := get(s, "points").([]any)
			if !ok || len(pts) != 6 {
				return errf("%s.hull.points must list 6 points (a wedge, gltfgen.wedge_hull)", w)
			}
			for j, p := range pts {
				if _, err := vec(p, fmt.Sprintf("%s.hull.points[%d]", w, j), 3); err != nil {
					return err
				}
			}
		}
	case "spawns":
		if _, err := vec(get(item, "position"), w+".position", 3); err != nil {
			return err
		}
		if _, err := strCheck(getOr(item, "title", ""), w+".title"); err != nil {
			return err
		}
	case "seats":
		if _, err := vec(get(item, "position"), w+".position", 3); err != nil {
			return err
		}
		if h, ok := item.Get("height"); ok {
			f, err := numCheck(h, w+".height", false)
			if err != nil {
				return err
			}
			if f < 0.1 || f > 2.0 {
				return errf("%s.height must be 0.1 to 2 metres", w)
			}
		}
	case "portals":
		if _, err := vec(get(item, "position"), w+".position", 3); err != nil {
			return err
		}
		if _, err := strCheck(get(item, "uri"), w+".uri"); err != nil {
			return err
		}
		if _, err := strCheck(getOr(item, "title", ""), w+".title"); err != nil {
			return err
		}
		if sz, ok := item.Get("size"); ok {
			if _, err := vec(sz, w+".size", 3); err != nil {
				return err
			}
		}
		if st, ok := item.Get("style"); ok {
			if version < 5 {
				return errf("%s.style needs version 5 (this file is version %d)", w, version)
			}
			if problems := checkPortalStyle(st); len(problems) > 0 {
				return errf("%s.style: %s", w, problems[0])
			}
		}
	default:
		if _, err := vec(get(item, "eye"), w+".eye", 3); err != nil {
			return err
		}
		if _, err := vec(get(item, "target"), w+".target", 3); err != nil {
			return err
		}
		if f, ok := item.Get("fov"); ok {
			if _, err := numCheck(f, w+".fov", true); err != nil {
				return err
			}
		}
	}
	return nil
}

// voxPathOK checks a .vox path: relative, inside the
// folder, with forward slashes, ending in .vox (PurePosixPath).
func voxPathOK(f string) bool {
	if strings.HasPrefix(f, "/") || strings.Contains(f, `\`) {
		return false
	}
	var name string
	for _, part := range strings.Split(f, "/") {
		if part == ".." {
			return false
		}
		if part != "" && part != "." {
			name = part
		}
	}
	i := strings.LastIndex(name, ".")
	return i > 0 && i < len(name)-1 && name[i:] == ".vox"
}

// fileOK is a relative path of plain
// characters with no ".." part, ending in one of exts.
func fileOK(f string, exts ...string) bool {
	if !reFileChars.MatchString(f) || strings.HasPrefix(f, "/") {
		return false
	}
	if slices.Contains(strings.Split(f, "/"), "..") {
		return false
	}
	for _, e := range exts {
		if strings.HasSuffix(f, e) && len(f) > len(e) {
			return true
		}
	}
	return false
}

// checkGridEntry checks a layer, prop or set
// model's name, .vox file, cube size, bounds, materials and collide.
func checkGridEntry(v any, w string, seen map[string]bool, version int, folder string) error {
	entry, ok := v.(*pyjson.Object)
	if !ok {
		return errf("%s must be an object", w)
	}
	name, err := nameCheck(get(entry, "name"), w+".name")
	if err != nil {
		return err
	}
	if seen[name] {
		return errf("%s.name %s is used twice", w, pyjson.ReprString(name))
	}
	seen[name] = true
	f, err := strCheck(get(entry, "file"), w+".file")
	if err != nil {
		return err
	}
	if !voxPathOK(f) {
		return errf("%s.file must be a .vox path inside the folder, like %s/%s.vox", w, folder, name)
	}
	if _, err := numCheck(get(entry, "voxel"), w+".voxel", true); err != nil {
		return err
	}
	b, ok := get(entry, "bounds").(*pyjson.Object)
	if !ok {
		return errf("%s.bounds must be {\"lo\": [x, y, z], \"hi\": [x, y, z]} in metres", w)
	}
	lo, err := vec(get(b, "lo"), w+".bounds.lo", 3)
	if err != nil {
		return err
	}
	hi, err := vec(get(b, "hi"), w+".bounds.hi", 3)
	if err != nil {
		return err
	}
	for k := range 3 {
		if hi[k] <= lo[k] {
			return errf("%s.bounds.hi must be above bounds.lo on every axis", w)
		}
	}
	if o, ok := entry.Get("origin"); ok {
		if _, err := vec(o, w+".origin", 3); err != nil {
			return err
		}
	}
	mats, ok := getOr(entry, "materials", pyjson.NewObject()).(*pyjson.Object)
	bad := !ok
	for _, k := range mats.Keys() {
		bad = bad || !slices.Contains(Materials, k) || k == "voxel"
	}
	if bad {
		return errf("%s.materials maps \"glow\" or \"water\" to lists of colour numbers (1-255)", w)
	}
	for _, k := range mats.Keys() {
		l, ok := get(mats, k).([]any)
		if !ok {
			return errf("%s.materials.%s must list colour numbers 1-255", w, k)
		}
		for j, item := range l {
			if _, _, err := materialEntry(item, k, fmt.Sprintf("%s.materials.%s[%d]", w, k, j), version); err != nil {
				return err
			}
		}
	}
	if c := getOr(entry, "collide", "auto"); c != "auto" && c != "none" {
		return errf("%s.collide must be \"auto\" or \"none\"", w)
	}
	return nil
}

// checkLogic checks panes, props, zones,
// interactables, npcs, sets and logic{}.
func checkLogic(doc *pyjson.Object, version int, layerNames map[string]bool) error {
	for _, k := range []string{"props", "zones", "interactables", "logic"} {
		if doc.Has(k) && version < 3 {
			return errf("%s needs %s version 3", k, Source)
		}
	}
	if doc.Has("panes") && version < 4 {
		return errf("panes needs %s version 4", Source)
	}
	panes, ok := getOr(doc, "panes", []any{}).([]any)
	if !ok {
		return errf("panes must be a list")
	}
	for i, x := range panes {
		w := fmt.Sprintf("panes[%d]", i)
		pn, ok := x.(*pyjson.Object)
		if !ok {
			return errf("%s must be an object", w)
		}
		if _, err := logicName(get(pn, "name"), w+".name"); err != nil {
			return err
		}
		if _, err := vec(get(pn, "position"), w+".position", 3); err != nil {
			return err
		}
		size, ok := get(pn, "size").([]any)
		good := ok && len(size) == 2
		for _, v := range size {
			f, isN := pyjson.Number(v)
			good = good && isN && f >= contract.MinPaneMetres && f <= contract.MaxPaneMetres
		}
		if !good {
			return errf("%s.size must be [width, height], each %g to %g metres", w, contract.MinPaneMetres, contract.MaxPaneMetres)
		}
		for _, k := range []string{"yaw", "pitch"} {
			if v, ok := pn.Get(k); ok {
				if _, err := numCheck(v, w+"."+k, false); err != nil {
					return err
				}
			}
		}
	}
	props, ok := getOr(doc, "props", []any{}).([]any)
	if !ok {
		return errf("props must be a list")
	}
	for i, x := range props {
		w := fmt.Sprintf("props[%d]", i)
		if err := checkGridEntry(x, w, layerNames, version, "props"); err != nil {
			return err
		}
		p := x.(*pyjson.Object)
		if _, err := vec(getOr(p, "position", []any{pyjson.Int(0), pyjson.Int(0), pyjson.Int(0)}), w+".position",
			3); err != nil {
			return err
		}
		if y, ok := p.Get("yaw"); ok {
			if _, err := numCheck(y, w+".yaw", false); err != nil {
				return err
			}
		}
		if getOr(p, "collide", "none") == "auto" && pyjson.Truthy(getOr(p, "yaw", pyjson.Int(0))) {
			return errf("%s: collide \"auto\" needs yaw 0 (add colliders by hand for a turned prop)", w)
		}
		if st, ok := p.Get("stamp"); ok {
			if version < 9 {
				return errf("%s.stamp needs %s version 9", w, Source)
			}
			if _, err := nameCheck(st, w+".stamp"); err != nil {
				return err
			}
		}
	}
	for _, key := range []string{"zones", "interactables"} {
		items, ok := getOr(doc, key, []any{}).([]any)
		if !ok {
			return errf("%s must be a list", key)
		}
		names := map[string]bool{}
		for i, x := range items {
			w := fmt.Sprintf("%s[%d]", key, i)
			item, ok := x.(*pyjson.Object)
			if !ok {
				return errf("%s must be an object", w)
			}
			name, err := logicName(get(item, "name"), w+".name")
			if err != nil {
				return err
			}
			if names[name] {
				return errf("%s.name %s is used twice", w, pyjson.ReprString(name))
			}
			names[name] = true
			if key == "zones" {
				b, ok := get(item, "box").(*pyjson.Object)
				if !ok {
					return errf("%s.box must be {\"lo\": [x, y, z], \"hi\": [x, y, z]} in metres", w)
				}
				lo, err := vec(get(b, "lo"), w+".box.lo", 3)
				if err != nil {
					return err
				}
				hi, err := vec(get(b, "hi"), w+".box.hi", 3)
				if err != nil {
					return err
				}
				for k := range 3 {
					if hi[k] <= lo[k] {
						return errf("%s.box.hi must be above box.lo on every axis", w)
					}
				}
				if r, ok := item.Get("round"); ok {
					if _, isB := r.(bool); !isB || version < 10 {
						return errf("%s.round is true or false (needs %s version 10)", w, Source)
					}
				}
				continue
			}
			if _, err := vec(get(item, "position"), w+".position", 3); err != nil {
				return err
			}
			if r, ok := item.Get("range"); ok {
				if _, err := numCheck(r, w+".range", true); err != nil {
					return err
				}
			}
			prompt, err := strCheck(getOr(item, "prompt", ""), w+".prompt")
			if err != nil {
				return err
			}
			if utf8.RuneCountInString(prompt) > contract.MaxPromptLen {
				return errf("%s.prompt is at most %d characters", w, contract.MaxPromptLen)
			}
			nodes, ok := getOr(item, "nodes", []any{}).([]any)
			for _, n := range nodes {
				s, isStr := n.(string)
				ok = ok && isStr && s != ""
			}
			if !ok {
				return errf("%s.nodes must list node names (props, layers)", w)
			}
		}
	}
	if err := checkNPCs(doc, version); err != nil {
		return err
	}
	if err := checkSets(doc, version); err != nil {
		return err
	}
	logic, ok := getOr(doc, "logic", pyjson.NewObject()).(*pyjson.Object)
	if !ok || len(sortedUnknown(logic, contract.SourceLogicSections, contract.SourceLogicValues)) > 0 {
		return errf("logic holds logic.json's %s (docs/logic.md); zones, interactables, npcs and sets have their own keys",
			strings.Join(append(slices.Clone(contract.SourceLogicSections), contract.SourceLogicValues...), ", "))
	}
	if logic.Has("portals") && version < 5 {
		return errf("logic.portals needs %s version 5", Source)
	}
	for _, k := range contract.SourceLogicValues {
		need := 7
		if k == "palettes" {
			need = 9
		} else if k == "game" {
			need = 10
		}
		if logic.Has(k) && version < need {
			return errf("logic.%s needs %s version %d", k, Source, need)
		}
	}
	most, extra := contract.MaxHud, hudKeys
	if version < 9 {
		most, extra = 3, []string{"icon", "label", "value"}
	}
	hud, ok := getOr(logic, "hud", []any{}).([]any)
	good := ok && len(hud) <= most
	for _, h := range hud {
		ho, isObj := h.(*pyjson.Object)
		good = good && isObj && ho.Has("icon") && ho.Has("label") && len(sortedUnknown(ho, extra)) == 0 &&
			(ho.Has("value") || ho.Has("timer"))
	}
	if !good {
		msg := fmt.Sprintf("logic.hud lists at most %d stats, each {\"icon\", \"label\", \"value\"}", most)
		if version >= 9 {
			msg += " (or \"timer\"), and \"if\" if it shows only sometimes"
		}
		return &Error{msg}
	}
	palettes, ok := getOr(logic, "palettes", pyjson.NewObject()).(*pyjson.Object)
	if !ok || palettes.Len() > contract.MaxPalettes {
		return errf("logic.palettes holds at most %d named colour lists", contract.MaxPalettes)
	}
	for _, name := range palettes.Keys() {
		if _, err := logicName(name, "logic.palettes name "+pyjson.ReprString(name)); err != nil {
			return err
		}
		if err := checkColours(get(palettes, name), "logic.palettes."+name); err != nil {
			return err
		}
	}
	if v, ok := logic.Get("min_app"); ok {
		s, err := strCheck(v, "logic.min_app")
		if err != nil {
			return err
		}
		if !reMinApp.MatchString(s) {
			return errf("logic.min_app must be a version such as 0.3.0")
		}
	}
	for _, k := range logic.Keys() {
		if slices.Contains(contract.SourceLogicValues, k) {
			continue
		}
		o, ok := get(logic, k).(*pyjson.Object)
		if !ok {
			return errf("logic.%s must be an object", k)
		}
		for _, name := range o.Keys() {
			if _, err := logicName(name, fmt.Sprintf("logic.%s name %s", k, pyjson.ReprString(name))); err != nil {
				return err
			}
		}
	}
	return nil
}

func checkColours(v any, where string) error {
	l, ok := v.([]any)
	good := ok && len(l) >= 1 && len(l) <= contract.MaxCanvasColours
	for _, c := range l {
		s, isStr := c.(string)
		good = good && isStr && reColour.MatchString(s)
	}
	if !good {
		return errf("%s lists 1 to %d colours as \"#rrggbb\"", where, contract.MaxCanvasColours)
	}
	return nil
}

// checkCanvases checks canvases[] (version 9).
func checkCanvases(doc *pyjson.Object, version int) error {
	canvases := getOr(doc, "canvases", []any{})
	if pyjson.Truthy(canvases) && version < 9 {
		return errf("canvases needs %s version 9", Source)
	}
	list, ok := canvases.([]any)
	if !ok || len(list) > contract.MaxCanvases {
		return errf("canvases lists at most %d canvases", contract.MaxCanvases)
	}
	var palettes *pyjson.Object
	if lg, ok := get(doc, "logic").(*pyjson.Object); ok {
		palettes, _ = get(lg, "palettes").(*pyjson.Object)
	}
	names := map[string]bool{}
	cells := 0
	for i, x := range list {
		w := fmt.Sprintf("canvases[%d]", i)
		c, ok := x.(*pyjson.Object)
		if !ok {
			return errf("%s must be an object", w)
		}
		if unknown := sortedUnknown(c, []string{"name", "position", "yaw"}, contract.SourceCanvasFields); len(unknown) > 0 {
			return errf("%s: unknown key %s", w, pyjson.ReprString(unknown[0]))
		}
		name, err := logicName(get(c, "name"), w+".name")
		if err != nil {
			return err
		}
		if names[name] {
			return errf("%s.name %s is used twice", w, pyjson.ReprString(name))
		}
		names[name] = true
		if _, err := vec(get(c, "position"), w+".position", 3); err != nil {
			return err
		}
		size, ok := get(c, "size").([]any)
		good := ok && len(size) == 3
		n := 1
		for _, v := range size {
			s, isInt := v.(pyjson.Int)
			good = good && isInt && s >= 1 && s <= contract.MaxCanvasSide
			n *= int(s)
		}
		if !good {
			return errf("%s.size is 3 whole numbers of cells, 1 to %d each", w, contract.MaxCanvasSide)
		}
		if n > contract.MaxCanvasCells {
			return errf("%s: %d cells, more than %d", w, n, contract.MaxCanvasCells)
		}
		cells += n
		voxel, err := numCheck(get(c, "voxel"), w+".voxel", true)
		if err != nil {
			return err
		}
		if voxel < 0.0625 || voxel > 1 {
			return errf("%s.voxel is 0.0625 to 1.0 metres", w)
		}
		yaw, isN := pyjson.Number(getOr(c, "yaw", pyjson.Int(0)))
		if !isN || (yaw != 0 && yaw != 90 && yaw != 180 && yaw != 270) {
			return errf("%s.yaw is 0, 90, 180 or 270", w)
		}
		if pal, ok := get(c, "palette").(string); ok {
			if !palettes.Has(pal) {
				return errf("%s.palette %s is not in logic.palettes", w, pyjson.ReprString(pal))
			}
		} else if err := checkColours(get(c, "palette"), w+".palette"); err != nil {
			return err
		}
		if v, ok := c.Get("initial"); ok {
			s, err := strCheck(v, w+".initial")
			if err != nil {
				return err
			}
			if !fileOK(s, ".vox") {
				return errf("%s.initial is a .vox file in the space folder (\"canvases/bench.vox\")", w)
			}
		}
		if b := getOr(c, "builders", "nobody"); b != "nobody" && b != "everyone" {
			return errf("%s.builders is \"nobody\" or \"everyone\" (rules change it: canvas_allow)", w)
		}
		if v, ok := c.Get("prompt"); ok {
			if _, err := strCheck(v, w+".prompt"); err != nil {
				return err
			}
		}
		if v, ok := c.Get("range"); ok {
			if _, err := numCheck(v, w+".range", true); err != nil {
				return err
			}
		}
	}
	if cells > contract.MaxAllCanvasCells {
		return errf("canvases: %d cells in all, more than %d", cells, contract.MaxAllCanvasCells)
	}
	return nil
}

// checkNPCs checks npcs[] (version 6).
func checkNPCs(doc *pyjson.Object, version int) error {
	for _, k := range []string{"npcs", "nav"} {
		if doc.Has(k) && version < 6 {
			return errf("%s needs %s version 6", k, Source)
		}
	}
	npcs, ok := getOr(doc, "npcs", []any{}).([]any)
	if !ok {
		return errf("npcs must be a list")
	}
	if len(npcs) > contract.MaxNpcs {
		return errf("npcs lists at most %d characters", contract.MaxNpcs)
	}
	names := map[string]bool{}
	if its, ok := get(doc, "interactables").([]any); ok {
		for _, it := range its {
			if o, ok := it.(*pyjson.Object); ok {
				if s, ok := get(o, "name").(string); ok {
					names[s] = true
				}
			}
		}
	}
	for i, x := range npcs {
		w := fmt.Sprintf("npcs[%d]", i)
		n, ok := x.(*pyjson.Object)
		if !ok {
			return errf("%s must be an object", w)
		}
		if unknown := sortedUnknown(n, []string{"name", "position", "yaw"}, contract.SourceNpcFields); len(unknown) > 0 {
			return errf("%s: unknown key %s", w, pyjson.ReprString(unknown[0]))
		}
		name, err := logicName(get(n, "name"), w+".name")
		if err != nil {
			return err
		}
		if names[name] {
			return errf("%s.name %s is used twice (npcs and interactables share names)", w, pyjson.ReprString(name))
		}
		names[name] = true
		if _, err := vec(get(n, "position"), w+".position", 3); err != nil {
			return err
		}
		if y, ok := n.Get("yaw"); ok {
			if _, err := numCheck(y, w+".yaw", false); err != nil {
				return err
			}
		}
		title, err := strCheck(getOr(n, "title", ""), w+".title")
		if err != nil {
			return err
		}
		if utf8.RuneCountInString(title) > contract.MaxNameLen {
			return errf("%s.title is at most %d characters", w, contract.MaxNameLen)
		}
		if n.Has("avatar") && n.Has("model") {
			return errf("%s: give avatar (a person) or model (a creature), not both", w)
		}
		if v, ok := n.Get("avatar"); ok {
			s, err := strCheck(v, w+".avatar")
			if err != nil {
				return err
			}
			if !reAvatar.MatchString(s) && !fileOK(s, ".glb", ".vrm") {
				return errf("%s.avatar must be builtin:<id>, or a .vrm or .glb file in the space", w)
			}
		}
		if v, ok := n.Get("model"); ok {
			s, err := strCheck(v, w+".model")
			if err != nil {
				return err
			}
			if !fileOK(s, ".glb") {
				return errf("%s.model must be a .glb file in the space", w)
			}
		}
		for _, lim := range []struct {
			k   string
			top float64
		}{{"speed", 6}, {"range", 10}, {"notice", 20}} {
			if v, ok := n.Get(lim.k); ok {
				f, err := numCheck(v, w+"."+lim.k, false)
				if err != nil {
					return err
				}
				if !(f > 0 && f <= lim.top) {
					return errf("%s.%s must be above 0 and at most %s", w, lim.k, pyjson.ReprValue(pyjson.Int(lim.top)))
				}
			}
		}
		prompt, err := strCheck(getOr(n, "prompt", ""), w+".prompt")
		if err != nil {
			return err
		}
		if utf8.RuneCountInString(prompt) > contract.MaxPromptLen {
			return errf("%s.prompt is at most %d characters", w, contract.MaxPromptLen)
		}
		for _, k := range []string{"look_at_players", "visible"} {
			if v, ok := n.Get(k); ok {
				if _, isBool := v.(bool); !isBool {
					return errf("%s.%s must be true or false", w, k)
				}
			}
		}
	}
	if nav, ok := doc.Get("nav"); ok && nav != "auto" {
		if problems := checkNav(nav, "nav"); len(problems) > 0 {
			return &Error{problems[0]}
		}
	}
	return nil
}

// checkNav lists the problems with a hand-made graph.
func checkNav(v any, where string) []string {
	g, ok := v.(*pyjson.Object)
	if !ok || g.Len() != 2 || !g.Has("points") || !g.Has("links") {
		return []string{where + ` must be "auto" or {"points": [[x, y, z]...], "links": [[a, b]...]}`}
	}
	pts, ok := get(g, "points").([]any)
	if !ok || len(pts) > contract.MaxNavPoints {
		return []string{fmt.Sprintf("%s.points must list at most %d points", where, contract.MaxNavPoints)}
	}
	for n, p := range pts {
		l, ok := p.([]any)
		good := ok && len(l) == 3
		for _, x := range l {
			good = good && isNum(x)
		}
		if !good {
			return []string{fmt.Sprintf("%s.points[%d] must be [x, y, z] in metres", where, n)}
		}
	}
	links, ok := get(g, "links").([]any)
	if !ok || len(links) > contract.MaxNavLinks {
		return []string{fmt.Sprintf("%s.links must list at most %d links", where, contract.MaxNavLinks)}
	}
	for n, x := range links {
		l, ok := x.([]any)
		good := ok && len(l) == 2
		for _, v := range l {
			i, isInt := v.(pyjson.Int)
			good = good && isInt && i >= 0 && int(i) < len(pts)
		}
		if good && pyjson.Equal(l[0], l[1]) {
			good = false
		}
		if !good {
			return []string{fmt.Sprintf("%s.links[%d] must join two different points by index", where, n)}
		}
	}
	return nil
}

// checkSets checks sets[] (version 7).
func checkSets(doc *pyjson.Object, version int) error {
	if doc.Has("sets") && version < 7 {
		return errf("sets needs %s version 7", Source)
	}
	sets, ok := getOr(doc, "sets", []any{}).([]any)
	if !ok || len(sets) > contract.MaxSets {
		return errf("sets must be a list of at most %d sets", contract.MaxSets)
	}
	taken := map[string]bool{}
	for _, key := range []string{"interactables", "npcs"} {
		if its, ok := get(doc, key).([]any); ok {
			for _, it := range its {
				if o, ok := it.(*pyjson.Object); ok {
					if s, ok := get(o, "name").(string); ok {
						taken[s] = true
					}
				}
			}
		}
	}
	for i, x := range sets {
		w := fmt.Sprintf("sets[%d]", i)
		st, ok := x.(*pyjson.Object)
		if !ok {
			return errf("%s must be an object", w)
		}
		if unknown := sortedUnknown(st, []string{"name", "models"}, contract.SourceSetFields); len(unknown) > 0 {
			return errf("%s: unknown key %s", w, pyjson.ReprString(unknown[0]))
		}
		if t, ok := st.Get("touch"); ok {
			f, isN := pyjson.Number(t)
			if !isN || f < 0 || f > contract.MaxSetTouch || version < 10 {
				return errf("%s.touch is 0 to %g metres (needs %s version 10)", w, contract.MaxSetTouch, Source)
			}
		}
		if t, ok := st.Get("spin"); ok {
			if _, isB := t.(bool); !isB || version < 10 {
				return errf("%s.spin is true or false (needs %s version 10)", w, Source)
			}
		}
		name, err := logicName(get(st, "name"), w+".name")
		if err != nil {
			return err
		}
		if taken[name] {
			return errf("%s.name %s is used twice (sets, npcs and interactables share names)", w, pyjson.ReprString(name))
		}
		taken[name] = true
		models, ok := get(st, "models").([]any)
		if !ok || len(models) < 1 || len(models) > contract.MaxSetModels {
			return errf("%s.models lists 1 to %d models, each a .vox like a prop's", w, contract.MaxSetModels)
		}
		seen := map[string]bool{}
		modelNames := map[string]bool{}
		for j, m := range models {
			mw := fmt.Sprintf("%s.models[%d]", w, j)
			if err := checkGridEntry(m, mw, seen, version, "sets/"+name); err != nil {
				return err
			}
			mo := m.(*pyjson.Object)
			mn, err := logicName(get(mo, "name"), mw+".name")
			if err != nil {
				return err
			}
			modelNames[mn] = true
			if getOr(mo, "collide", "none") != "none" {
				return errf("%s: set models never collide", mw)
			}
		}
		if st.Has("positions") == st.Has("grid") {
			return errf("%s: give positions or grid", w)
		}
		if st.Has("positions") {
			pts, ok := get(st, "positions").([]any)
			if !ok || len(pts) < 1 || len(pts) > contract.MaxSetItems {
				return errf("%s.positions lists 1 to %d points", w, contract.MaxSetItems)
			}
			for j, p := range pts {
				if _, err := vec(p, fmt.Sprintf("%s.positions[%d]", w, j), 3); err != nil {
					return err
				}
			}
		} else {
			g, ok := get(st, "grid").(*pyjson.Object)
			if !ok || g.Len() != 4 || len(sortedUnknown(g, []string{"at", "columns", "rows", "step"})) > 0 {
				return errf("%s.grid is {\"at\", \"columns\", \"rows\", \"step\": [x, z]}", w)
			}
			if _, err := vec(get(g, "at"), w+".grid.at", 3); err != nil {
				return err
			}
			if _, err := vec(get(g, "step"), w+".grid.step", 2); err != nil {
				return err
			}
			cols, ok1 := intLike(get(g, "columns"))
			rows, ok2 := intLike(get(g, "rows"))
			if !(ok1 && ok2 && cols >= 1 && rows >= 1 && cols*rows <= contract.MaxSetItems) {
				return errf("%s.grid: columns and rows are whole numbers, %d items at most", w, contract.MaxSetItems)
			}
		}
		if ini := getOr(st, "initial", ""); ini != "" {
			s, isStr := ini.(string)
			if !isStr || !modelNames[s] {
				return errf("%s.initial must name one of its models", w)
			}
		}
		prompts, ok := getOr(st, "prompts", pyjson.NewObject()).(*pyjson.Object)
		good := ok
		for _, k := range prompts.Keys() {
			s, isStr := get(prompts, k).(string)
			good = good && modelNames[k] && isStr && utf8.RuneCountInString(s) <= contract.MaxPromptLen
		}
		if !good {
			return errf("%s.prompts maps its model names to prompts of at most %d characters", w, contract.MaxPromptLen)
		}
		labels, ok := getOr(st, "labels", []any{}).([]any)
		good = ok
		for _, l := range labels {
			s, isStr := l.(string)
			good = good && isStr && utf8.RuneCountInString(s) <= contract.MaxSetLabel
		}
		if !good {
			return errf("%s.labels lists texts of at most %d characters", w, contract.MaxSetLabel)
		}
		for _, k := range []string{"yaw", "range"} {
			if v, ok := st.Get(k); ok {
				if _, err := numCheck(v, w+"."+k, false); err != nil {
					return err
				}
			}
		}
	}
	return nil
}

// intLike is a whole number, bools included.
func intLike(v any) (int, bool) {
	switch x := v.(type) {
	case pyjson.Int:
		return int(x), true
	case bool:
		return b2i(x), true
	}
	return 0, false
}

// Portal styles: the build's check, with its messages.
var (
	styleEnums = map[string][]string{
		"frame":      contract.PortalFrames,
		"surface":    contract.PortalSurfaces,
		"particles":  contract.PortalParticles,
		"transition": contract.PortalTransitions,
		"arrive":     contract.PortalArrives,
	}
)

func checkPortalStyle(v any) []string {
	style, ok := v.(*pyjson.Object)
	if !ok {
		return []string{"must be an object"}
	}
	var out []string
	ks := slices.Clone(style.Keys())
	sort.Strings(ks)
	for _, key := range ks {
		val := get(style, key)
		s, isStr := val.(string)
		switch {
		case styleEnums[key] != nil:
			if !isStr || !slices.Contains(styleEnums[key], s) {
				out = append(out, fmt.Sprintf("%s %s is not one of %s", key, pyjson.ReprValue(val),
					strings.Join(styleEnums[key], ", ")))
			}
		case key == "sound" || key == "enter_sound":
			builtIn := contract.PortalSounds
			if key == "enter_sound" {
				builtIn = contract.PortalEnterSounds
			}
			if !isStr || (!slices.Contains(builtIn, s) && !(strings.HasSuffix(strings.ToLower(s), ".ogg") && inside(s))) {
				out = append(out, fmt.Sprintf("%s %s is neither a built-in sound (%s) nor an .ogg file inside the "+
					"space folder", key, pyjson.ReprValue(val), strings.Join(builtIn, ", ")))
			}
		case key == "texture":
			okExt := false
			for _, e := range contract.PortalTextureTypes {
				okExt = okExt || strings.HasSuffix(strings.ToLower(s), e)
			}
			if !isStr || !inside(s) || !okExt {
				out = append(out, fmt.Sprintf("texture %s must be a .png, .jpg or .ktx2 file inside the space folder",
					pyjson.ReprValue(val)))
			}
		case key == "scroll":
			l, isList := val.([]any)
			good := isList && len(l) == 2
			big := 0.0
			for _, x := range l {
				f, isN := pyjson.Number(x)
				good = good && isN
				if f < 0 {
					f = -f
				}
				big = max(big, f)
			}
			if !good {
				out = append(out, "scroll must be two numbers [x, y]")
			} else if big > contract.MaxPortalScroll {
				out = append(out, fmt.Sprintf("scroll must stay within ±%g repeats a second", contract.MaxPortalScroll))
			}
		case key == "color":
			if !isStr || !reColour.MatchString(s) {
				out = append(out, fmt.Sprintf("color %s must look like #8fb6ff", pyjson.ReprValue(val)))
			}
		case key == "label":
			if !isStr {
				out = append(out, "label must be text")
			} else if n := utf8.RuneCountInString(s); n > contract.MaxPortalLabel {
				out = append(out, fmt.Sprintf("label is %d characters, at most %d", n, contract.MaxPortalLabel))
			}
		}
	}
	return out
}

// inside: a relative path that stays in the folder.
func inside(p string) bool {
	if p == "" || len(p) > contract.MaxPathBytes || strings.HasPrefix(p, "/") || strings.Contains(p, `\`) || strings.Contains(p, "://") {
		return false
	}
	c := path.Clean(p)
	return c != ".." && !strings.HasPrefix(c, "../")
}
