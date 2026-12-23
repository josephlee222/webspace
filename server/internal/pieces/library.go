// Package pieces expands a voxel space source's pieces (docs/pieces.md):
// signs, doors, NPCs, a coin hunt and the rest of the piece library, each a
// webspace-piece/1 template of what the editor's inspector shows and what the
// piece becomes.
//
// The library is the folder library/, built into wsd: the templates, the
// When/Then steps (steps.json), the block font (font.json) and the sounds.
// tools/build.py copies its JSON files into the app for the editor.
// testdata/expected holds what every template's example becomes and
// testdata/logic a `wsd logic test` script for each.
package pieces

import (
	"embed"
	"fmt"
	"io/fs"
	"path"
	"regexp"
	"slices"
	"sort"
	"strings"
	"sync"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Formats and fixed names.
const (
	Format       = "webspace-piece/1"
	StepsFormat  = "webspace-piece-steps/1"
	PartFormat   = "webspace-piece-part/1"
	FontFormat   = "webspace-block-font/1"
	RulesFormat  = "webspace-rules/1"
	PiecesRules  = "pieces.json" // in logic/, listed by rules.json's include
	RulesFile    = "logic/rules.json"
	ModelsDir    = "pieces" // generated models: pieces/<piece>/<model>.vox (never written)
	ModelMaxSide = 128
	defaultText  = 40

	stepsFile = "steps.json"
	fontFile  = "font.json"
	sharedDir = "shared"
)

var (
	paramKeys    = []string{"name", "type", "title", "help", "default", "min", "max", "max_length", "choices", "kinds", "answers", "event", "min_items", "max_items", "player", "charset", "optional", "none"}
	templateKeys = []string{"format", "kind", "title", "icon", "category", "summary", "min_app", "yaw_step", "hangs", "answers", "events", "uses", "game", "params", "values", "example", "build"}
	// ListKeys are the source's lists a piece adds to.
	ListKeys      = []string{"spawns", "portals", "lights", "colliders", "props", "pictures", "zones", "interactables", "panes", "npcs", "sets", "canvases"}
	buildKeys     = append(slices.Clone(ListKeys), "logic", "nav", "rules", "files")
	logicSections = append(slices.Clone(contract.SourceLogicSections), "palettes")
	rulesMaps     = []string{"vars", "player_vars", "private", "private_player_vars", "data", "procs", "machines"}
	rulesLists    = []string{"timers", "saved"}
	rulesOrder    = []string{"vars", "player_vars", "private", "private_player_vars", "data", "timers", "saved", "procs", "machines", "rules"}
	modelVoxels   = []float64{0.0625, 0.125, 0.25, 0.5, 1.0}

	reLogicName = regexp.MustCompile(`^` + contract.NamePattern + `$`)
	reColour    = regexp.MustCompile(`^` + contract.ColourPattern + `$`)
	rePicture   = regexp.MustCompile(`^` + contract.PicturePattern + `$`)
	reAvatar    = regexp.MustCompile(`^` + contract.AvatarPattern + `$`)
	reVersion   = regexp.MustCompile(`^` + contract.VersionPattern + `$`)
	reParamName = regexp.MustCompile(`^[a-z][a-z0-9_]{0,23}$`)
	reFull      = regexp.MustCompile(`^\$\{([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)*)\}$`)
	rePart      = regexp.MustCompile(`\$\{([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)*)\}`)
)

// Error is a wrong piece, setting or template; the message names it.
type Error struct{ msg string }

func (e *Error) Error() string { return e.msg }

func errf(format string, a ...any) error { return &Error{fmt.Sprintf(format, a...)} }

//go:embed library
var embedded embed.FS

// Library is the piece templates, the When/Then steps, the block font and
// the sounds.
type Library struct {
	Templates map[string]*pyjson.Object
	Steps     *pyjson.Object            // Then lines, by name
	Ifs       *pyjson.Object            // If lines
	Whens     *pyjson.Object            // what a game's rules listen for
	Shared    map[string]*pyjson.Object // builds several pieces or a game use
	Font      *Font
	Sounds    []string
	Pictures  []string // built-in pictures, "builtin:<name>"
	files     fs.FS
}

// Kinds lists the template names in order.
func (l *Library) Kinds() []string {
	out := make([]string, 0, len(l.Templates))
	for k := range l.Templates {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// builtinPicture is what a built-in picture's name starts with.
const builtinPicture = "builtin:"

// Picture is a built-in picture's PNG, by its name ("builtin:hills").
func (l *Library) Picture(name string) ([]byte, error) {
	if !slices.Contains(l.Pictures, name) {
		return nil, errf("there is no built-in picture %s (there are %s)", pyjson.ReprString(name), strings.Join(l.Pictures, ", "))
	}
	return l.File("pictures/" + strings.TrimPrefix(name, builtinPicture) + ".png")
}

// File reads a file of the library (a sound, a picture), by its path in it.
func (l *Library) File(rel string) ([]byte, error) {
	if rel == "" || strings.HasPrefix(rel, "/") || slices.Contains(strings.Split(rel, "/"), "..") {
		return nil, errf("library file %s is outside the library", pyjson.ReprString(rel))
	}
	data, err := fs.ReadFile(l.files, rel)
	if err != nil {
		return nil, errf("library file %s not found", pyjson.ReprString(rel))
	}
	return data, nil
}

var (
	defaultOnce sync.Once
	defaultLib  *Library
	defaultErr  error
)

// Default is the library wsd ships with.
func Default() (*Library, error) {
	defaultOnce.Do(func() {
		sub, err := fs.Sub(embedded, "library")
		if err != nil {
			defaultErr = err
			return
		}
		defaultLib, defaultErr = Load(sub)
	})
	return defaultLib, defaultErr
}

// Load reads and checks a library: *.json templates, steps.json, font.json
// sounds/*.wav and pictures/*.png.
func Load(fsys fs.FS) (*Library, error) {
	raw, err := fs.ReadFile(fsys, stepsFile)
	if err != nil {
		return nil, err
	}
	sv, err := pyjson.Parse(raw)
	if err != nil {
		return nil, fmt.Errorf("steps.json: %v", err)
	}
	so, _ := sv.(*pyjson.Object)
	if so == nil || get(so, "format") != StepsFormat {
		return nil, errf("steps.json: format must be %s with a steps object", pyjson.ReprString(StepsFormat))
	}
	steps, ifs, whens := asObject(get(so, "steps")), asObject(get(so, "if")), asObject(get(so, "when"))
	if steps == nil {
		return nil, errf("steps.json: format must be %s with a steps object", pyjson.ReprString(StepsFormat))
	}
	raw, err = fs.ReadFile(fsys, fontFile)
	if err != nil {
		return nil, err
	}
	font, err := loadFont(raw)
	if err != nil {
		return nil, err
	}
	lib := &Library{Templates: map[string]*pyjson.Object{}, Steps: steps, Ifs: ifs, Whens: whens,
		Shared: map[string]*pyjson.Object{}, Font: font, files: fsys}
	if err := lib.loadShared(fsys); err != nil {
		return nil, err
	}
	if wavs, err := fs.Glob(fsys, "sounds/*.wav"); err == nil {
		for _, w := range wavs {
			lib.Sounds = append(lib.Sounds, strings.TrimSuffix(path.Base(w), ".wav"))
		}
		sort.Strings(lib.Sounds)
	}
	if pngs, err := fs.Glob(fsys, "pictures/*.png"); err == nil {
		for _, p := range pngs {
			lib.Pictures = append(lib.Pictures, builtinPicture+strings.TrimSuffix(path.Base(p), ".png"))
		}
		sort.Strings(lib.Pictures)
	}
	names, err := fs.Glob(fsys, "*.json")
	if err != nil {
		return nil, err
	}
	for _, n := range names {
		if n == stepsFile || n == fontFile {
			continue
		}
		data, err := fs.ReadFile(fsys, n)
		if err != nil {
			return nil, err
		}
		v, err := pyjson.Parse(data)
		if err != nil {
			return nil, fmt.Errorf("library/%s: %v", n, err)
		}
		o, _ := v.(*pyjson.Object)
		if o == nil {
			return nil, errf("library/%s: format must be %s", n, pyjson.ReprString(Format))
		}
		lib.Templates[strings.TrimSuffix(n, ".json")] = o
	}
	for _, kind := range lib.Kinds() {
		if err := lib.checkTemplate(lib.Templates[kind], kind); err != nil {
			return nil, err
		}
	}
	for _, d := range []struct {
		defs *pyjson.Object
		does string // the key that says what the line does
		keys []string
	}{{steps, "do", []string{"do", "build"}}, {ifs, "test", []string{"test", "side", "values"}},
		{whens, "rules", []string{"rules", "side", "build"}}} {
		for _, name := range d.defs.Keys() {
			if err := checkLineDef(name, get(d.defs, name), d.does, d.keys); err != nil {
				return nil, err
			}
		}
	}
	return lib, nil
}

// loadShared reads shared/*.json: builds that more than one piece brings
// (a template's "uses"), and the round a game runs.
func (l *Library) loadShared(fsys fs.FS) error {
	names, err := fs.Glob(fsys, sharedDir+"/*.json")
	if err != nil {
		return err
	}
	for _, n := range names {
		data, err := fs.ReadFile(fsys, n)
		if err != nil {
			return err
		}
		v, err := pyjson.Parse(data)
		if err != nil {
			return fmt.Errorf("library/%s: %v", n, err)
		}
		o := asObject(v)
		if get(o, "format") != PartFormat || asObject(get(o, "build")) == nil || unknownKey(o, []string{"format", "about", "build"}) != "" {
			return errf("library/%s: format must be %s, with about and build", n, pyjson.ReprString(PartFormat))
		}
		l.Shared[strings.TrimSuffix(path.Base(n), ".json")] = o
	}
	return nil
}

func get(o *pyjson.Object, k string) any {
	if o == nil {
		return nil
	}
	v, _ := o.Get(k)
	return v
}

func strOf(v any) string { s, _ := v.(string); return s }

func objList(v any) []any { l, _ := v.([]any); return l }

func unknownKey(o *pyjson.Object, known ...[]string) string {
	var bad []string
	for _, k := range o.Keys() {
		ok := false
		for _, set := range known {
			if slices.Contains(set, k) {
				ok = true
				break
			}
		}
		if !ok {
			bad = append(bad, k)
		}
	}
	sort.Strings(bad)
	if len(bad) == 0 {
		return ""
	}
	return bad[0]
}

func (l *Library) checkTemplate(t *pyjson.Object, kind string) error {
	w := "library/" + kind + ".json"
	if get(t, "format") != Format {
		return errf("%s: format must be %s", w, pyjson.ReprString(Format))
	}
	if k := unknownKey(t, templateKeys); k != "" {
		return errf("%s: unknown key %s", w, pyjson.ReprString(k))
	}
	if get(t, "kind") != kind || !reLogicName.MatchString(kind) {
		return errf("%s: kind must be the file's name", w)
	}
	for _, k := range []string{"title", "summary"} {
		if strOf(get(t, k)) == "" {
			return errf("%s: %s is required", w, k)
		}
	}
	if !slices.Contains(contract.PieceCategories, strOf(get(t, "category"))) {
		return errf("%s: category is one of %s", w, strings.Join(contract.PieceCategories, ", "))
	}
	if v, ok := t.Get("min_app"); ok && !reVersion.MatchString(strOf(v)) {
		return errf("%s: min_app is a version such as 0.3.0", w)
	}
	if v, ok := t.Get("yaw_step"); ok {
		if n, isNum := pyjson.Number(v); !isNum || (n != 1 && n != 90) {
			return errf("%s: yaw_step is 90 (quarter turns only) or 1", w)
		}
	}
	if v, ok := t.Get("answers"); ok {
		l, isList := v.([]any)
		bad := !isList
		for _, a := range l {
			if !reLogicName.MatchString(strOf(a)) {
				bad = true
			}
		}
		if bad {
			return errf("%s: answers lists event names", w)
		}
	}
	if v, ok := t.Get("events"); ok {
		o := asObject(v)
		for _, k := range o.Keys() {
			if ev := asObject(get(o, k)); !reLogicName.MatchString(k) || strOf(get(ev, "when")) == "" {
				return errf("%s: events maps what can happen at the piece to a rule's when and filter", w)
			}
		}
		if o == nil {
			return errf("%s: events must be an object", w)
		}
	}
	for _, u := range objList(get(t, "uses")) {
		if l.Shared[strOf(u)] == nil {
			return errf("%s: uses names a file of library/%s", w, sharedDir)
		}
	}
	params, ok := get(t, "params").([]any)
	if v, has := t.Get("hangs"); has && v != "" && !slices.ContainsFunc(objList(params), func(p any) bool {
		return get(asObject(p), "name") == v && get(asObject(p), "type") == "number"
	}) {
		return errf("%s: hangs names the number setting that says how high, or is \"\" (the piece itself is up there)", w)
	}
	if !ok {
		return errf("%s: params must be a list", w)
	}
	seen := map[string]bool{}
	for j, pv := range params {
		pw := fmt.Sprintf("%s params[%d]", w, j)
		p, _ := pv.(*pyjson.Object)
		if p == nil || unknownKey(p, paramKeys) != "" {
			return errf("%s: an object of %s", pw, strings.Join(paramKeys, ", "))
		}
		name := strOf(get(p, "name"))
		if !reParamName.MatchString(name) || seen[name] || slices.Contains(contract.PieceBuiltins, name) {
			return errf("%s: name must be new, lower case letters, digits and _, not a built-in", pw)
		}
		seen[name] = true
		if !slices.Contains(contract.PieceParamTypes, strOf(get(p, "type"))) {
			return errf("%s: type is one of %s", pw, strings.Join(contract.PieceParamTypes, ", "))
		}
		if strOf(get(p, "title")) == "" {
			return errf("%s: title is required", pw)
		}
		def, ok := p.Get("default")
		if !ok {
			return errf("%s: default is required", pw)
		}
		if get(p, "type") == "choice" {
			cs, isList := get(p, "choices").([]any)
			bad := !isList || len(cs) == 0
			for _, c := range cs {
				if _, isStr := c.(string); !isStr {
					bad = true
				}
			}
			if bad {
				return errf("%s: a choice lists its choices", pw)
			}
		}
		if _, err := l.value(p, def, pw+".default", nil, true); err != nil {
			return err
		}
	}
	b, _ := get(t, "build").(*pyjson.Object)
	if b == nil || unknownKey(b, buildKeys) != "" {
		return errf("%s: build holds only %s", w, strings.Join(buildKeys, ", "))
	}
	if _, ok := get(t, "example").(*pyjson.Object); !ok {
		return errf("%s: example is a piece's position, yaw and settings", w)
	}
	return nil
}

// checkLineDef checks one When, If or Then line of steps.json: does is the
// key that says what it does.
func checkLineDef(name string, v any, does string, keys []string) error {
	w := "steps.json " + name
	st, _ := v.(*pyjson.Object)
	if !reLogicName.MatchString(name) || st == nil ||
		unknownKey(st, []string{"title", "icon", "says", "says_not", "player", "game", "teams", "lives", "fields"}, keys) != "" {
		return errf("%s: title, icon, says, says_not, player, game, teams, lives, fields, %s", w, strings.Join(keys, " and "))
	}
	if _, ok := get(st, "title").(string); !ok || !st.Has(does) {
		return errf("%s: title and %s are required", w, does)
	}
	if does != "test" {
		if _, ok := get(st, does).([]any); !ok {
			return errf("%s: %s must be a list", w, does)
		}
	}
	for j, fv := range objList(get(st, "fields")) {
		f, _ := fv.(*pyjson.Object)
		typ := strOf(get(f, "type"))
		if f == nil || !slices.Contains(contract.PieceParamTypes, typ) || typ == "steps" {
			return errf("%s fields[%d]: a param without steps", w, j)
		}
		if _, ok := get(f, "name").(string); !ok {
			return errf("%s fields[%d]: a param without steps", w, j)
		}
	}
	return nil
}
