// Package pieces expands a voxel space source's pieces (0.4.0 M22-C,
// docs/pieces.md): signs, doors, NPCs, a coin hunt and the rest of the piece
// library, each a webspace-piece/1 template of what the editor's inspector
// shows and what the piece becomes.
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

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Formats and fixed names.
const (
	Format       = "webspace-piece/1"
	StepsFormat  = "webspace-piece-steps/1"
	FontFormat   = "webspace-block-font/1"
	RulesFormat  = "webspace-rules/1"
	PiecesRules  = "pieces.json" // in logic/, listed by rules.json's include
	RulesFile    = "logic/rules.json"
	ModelsDir    = "pieces" // generated models: pieces/<piece>/<model>.vox (never written)
	MaxPieces    = 256
	MaxName      = 16 // a piece's name prefixes what it makes; logic names stop at 32
	MaxSteps     = 6
	ModelMaxSide = 128
	defaultText  = 40

	stepsFile = "steps.json"
	fontFile  = "font.json"
)

var (
	categories   = []string{"arrive", "signs", "light_sound", "people", "interactive", "games"}
	paramTypes   = []string{"text", "name", "address", "number", "int", "bool", "colour", "choice", "point", "points", "spawn", "piece", "avatar", "sound", "steps", "lines", "questions"}
	paramKeys    = []string{"name", "type", "title", "help", "default", "min", "max", "max_length", "choices", "kinds", "answers", "min_items", "max_items", "player", "charset", "optional"}
	templateKeys = []string{"format", "kind", "title", "category", "summary", "min_app", "yaw_step", "answers", "params", "values", "example", "build"}
	// ListKeys are the source's lists a piece adds to.
	ListKeys      = []string{"spawns", "portals", "lights", "colliders", "props", "zones", "interactables", "panes", "npcs", "sets", "canvases"}
	buildKeys     = append(slices.Clone(ListKeys), "logic", "nav", "rules", "files")
	logicSections = []string{"things", "lights", "panes", "sounds", "portals", "palettes"}
	rulesMaps     = []string{"vars", "player_vars", "private", "private_player_vars", "data", "procs", "machines"}
	rulesLists    = []string{"timers", "saved"}
	rulesOrder    = []string{"vars", "player_vars", "private", "private_player_vars", "data", "timers", "saved", "procs", "machines", "rules"}
	modelVoxels   = []float64{0.0625, 0.125, 0.25, 0.5, 1.0}
	builtins      = []string{"name", "kind", "x", "y", "z", "yaw", "position", "i", "n", "owner", "player"}

	reLogicName = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]{0,31}$`)
	reColour    = regexp.MustCompile(`^#[0-9a-fA-F]{6}$`)
	reAvatar    = regexp.MustCompile(`^builtin:[a-z0-9_-]{1,32}$`)
	reVersion   = regexp.MustCompile(`^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$`)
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
	Steps     *pyjson.Object
	Font      *Font
	Sounds    []string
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

// File reads a file of the library (a sound), by its path in it.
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
// and sounds/*.wav.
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
	steps, _ := get(so, "steps").(*pyjson.Object)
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
	lib := &Library{Templates: map[string]*pyjson.Object{}, Steps: steps, Font: font, files: fsys}
	if wavs, err := fs.Glob(fsys, "sounds/*.wav"); err == nil {
		for _, w := range wavs {
			lib.Sounds = append(lib.Sounds, strings.TrimSuffix(path.Base(w), ".wav"))
		}
		sort.Strings(lib.Sounds)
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
	for _, name := range steps.Keys() {
		if err := checkStepDef(name, get(steps, name)); err != nil {
			return nil, err
		}
	}
	return lib, nil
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
	if !slices.Contains(categories, strOf(get(t, "category"))) {
		return errf("%s: category is one of %s", w, strings.Join(categories, ", "))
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
	params, ok := get(t, "params").([]any)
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
		if !reParamName.MatchString(name) || seen[name] || slices.Contains(builtins, name) {
			return errf("%s: name must be new, lower case letters, digits and _, not a built-in", pw)
		}
		seen[name] = true
		if !slices.Contains(paramTypes, strOf(get(p, "type"))) {
			return errf("%s: type is one of %s", pw, strings.Join(paramTypes, ", "))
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

func checkStepDef(name string, v any) error {
	w := "steps.json " + name
	st, _ := v.(*pyjson.Object)
	if !reLogicName.MatchString(name) || st == nil || unknownKey(st, []string{"title", "player", "fields", "do", "build"}) != "" {
		return errf("%s: title, player, fields, do and build", w)
	}
	if _, ok := get(st, "title").(string); !ok {
		return errf("%s: title and do are required", w)
	}
	if _, ok := get(st, "do").([]any); !ok {
		return errf("%s: title and do are required", w)
	}
	for j, fv := range objList(get(st, "fields")) {
		f, _ := fv.(*pyjson.Object)
		typ := strOf(get(f, "type"))
		if f == nil || !slices.Contains(paramTypes, typ) || typ == "steps" {
			return errf("%s fields[%d]: a param without steps", w, j)
		}
		if _, ok := get(f, "name").(string); !ok {
			return errf("%s fields[%d]: a param without steps", w, j)
		}
	}
	return nil
}
