package pieces

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"maps"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pyjson"
	"github.com/josephlee222/webspace/server/internal/voxfile"
)

// update rewrites testdata/expected with what the examples become now:
//
//	go test ./internal/pieces -update
var update = flag.Bool("update", false, "rewrite the expected expansions in testdata")

func golden(e *Expansion) *pyjson.Object {
	one := func(data []byte) any {
		if v, err := pyjson.Parse(data); err == nil {
			return pyjson.NewObject("json", v)
		}
		sum := sha256.Sum256(data)
		return pyjson.NewObject("sha256", hex.EncodeToString(sum[:]), "bytes", pyjson.Int(len(data)))
	}
	model := func(data []byte) any {
		o := one(data).(*pyjson.Object)
		o.Set("cubes", cubes(data))
		return o
	}
	files := pyjson.NewObject()
	for _, k := range e.FileNames() {
		files.Set(k, one(e.Files[k]))
	}
	var names []string
	for k := range e.Models {
		names = append(names, k)
	}
	models := pyjson.NewObject()
	for _, k := range sortStrings(names) {
		models.Set(k, model(e.Models[k]))
	}
	return pyjson.NewObject("doc", e.Doc, "files", files, "models", models)
}

// cubes counts a model's cubes by colour: the app's previews are tested
// against it (client/tests/test_creator_pieces.gd).
func cubes(vox []byte) *pyjson.Object {
	w, err := voxfile.Read(vox)
	if err != nil {
		panic(err)
	}
	var n [256]int
	for _, c := range w.Cells {
		n[c]++
	}
	out := pyjson.NewObject()
	for c := 1; c < len(n); c++ {
		if n[c] > 0 {
			p := w.Palette[c-1]
			out.Set(fmt.Sprintf("#%02x%02x%02x", p[0], p[1], p[2]), pyjson.Int(n[c]))
		}
	}
	return out
}

func sortStrings(s []string) []string {
	sort.Strings(s)
	return s
}

// TestExamplesExpandAsExpected expands every template's example and compares
// it with testdata/expected.
func TestExamplesExpandAsExpected(t *testing.T) {
	lib, err := Default()
	if err != nil {
		t.Fatal(err)
	}
	if len(lib.Templates) < 19 {
		t.Fatalf("%d templates", len(lib.Templates))
	}
	for _, kind := range lib.Kinds() {
		t.Run(kind, func(t *testing.T) {
			exp, err := lib.Expand(lib.ExampleDoc(kind), nil)
			if err != nil {
				t.Fatal(err)
			}
			got := append(pyjson.Indent(golden(exp), 2), '\n')
			path := filepath.Join("testdata", "expected", kind+".json")
			if *update {
				if err := os.WriteFile(path, got, 0o644); err != nil {
					t.Fatal(err)
				}
				return
			}
			want, err := os.ReadFile(path)
			if err != nil {
				t.Fatal(err)
			}
			if string(got) != string(want) {
				gl, wl := strings.Split(string(got), "\n"), strings.Split(string(want), "\n")
				for i := range min(len(gl), len(wl)) {
					if gl[i] != wl[i] {
						t.Fatalf("line %d:\n got  %s\n want %s", i+1, gl[i], wl[i])
					}
				}
				t.Fatalf("lengths differ: %d lines, want %d", len(gl), len(wl))
			}
		})
	}
	files, _ := filepath.Glob(filepath.Join("testdata", "expected", "*.json"))
	if len(files) != len(lib.Templates) {
		t.Errorf("%d expected expansions for %d templates", len(files), len(lib.Templates))
	}
}

// A piece that adds rules has a logic test (voxbuild's TestPieceLogicTests
// plays them).
func TestPiecesWithRulesHaveALogicTest(t *testing.T) {
	lib := library(t)
	for _, kind := range lib.Kinds() {
		exp := expandOK(t, lib, lib.ExampleDoc(kind))
		if _, rules := exp.Files["logic/pieces.json"]; !rules {
			continue
		}
		if _, err := os.Stat(filepath.Join("testdata", "logic", kind+".json")); err != nil {
			t.Errorf("no logic test for %s: %v", kind, err)
		}
	}
}

// docs/schemas/piece.schema.json is for authors' editors: its lists are ours.
func TestPieceSchemaMatches(t *testing.T) {
	b, err := os.ReadFile(filepath.Join("..", "..", "..", "docs", "schemas", "piece.schema.json"))
	if err != nil {
		t.Fatal(err)
	}
	type schema struct {
		Const      string
		Enum       []any
		Properties map[string]*schema
		Defs       map[string]*schema `json:"$defs"`
	}
	var s schema
	if err := json.Unmarshal(b, &s); err != nil {
		t.Fatal(err)
	}
	same := func(what string, got map[string]*schema, want []string) {
		t.Helper()
		if g, w := slices.Sorted(maps.Keys(got)), slices.Sorted(slices.Values(want)); !slices.Equal(g, w) {
			t.Errorf("%s: schema %v, Go %v", what, g, w)
		}
	}
	if s.Properties["format"].Const != Format {
		t.Errorf("format %q", s.Properties["format"].Const)
	}
	same("template keys", s.Properties, templateKeys)
	same("param keys", s.Defs["param"].Properties, paramKeys)
	same("build keys", s.Properties["build"].Properties, buildKeys)
	for what, lists := range map[string]struct {
		got  []any
		want []string
	}{"categories": {s.Properties["category"].Enum, contract.PieceCategories},
		"param types": {s.Defs["param"].Properties["type"].Enum, contract.PieceParamTypes}} {
		if !slices.EqualFunc(lists.got, lists.want, func(g any, w string) bool { return g == w }) {
			t.Errorf("%s: schema %v, Go %v", what, lists.got, lists.want)
		}
	}
}

func library(t *testing.T) *Library {
	t.Helper()
	lib, err := Default()
	if err != nil {
		t.Fatal(err)
	}
	return lib
}

func expandOK(t *testing.T, lib *Library, doc *pyjson.Object) *Expansion {
	t.Helper()
	exp, err := lib.Expand(doc, nil)
	if err != nil {
		t.Fatal(err)
	}
	return exp
}

// pieceAt is the doc's i-th piece.
func pieceAt(doc *pyjson.Object, i int) *pyjson.Object {
	return get(doc, "pieces").([]any)[i].(*pyjson.Object)
}

func settingsAt(doc *pyjson.Object, i int) *pyjson.Object {
	return get(pieceAt(doc, i), "settings").(*pyjson.Object)
}

func parse(t *testing.T, text string) any {
	t.Helper()
	v, err := pyjson.Parse([]byte(text))
	if err != nil {
		t.Fatal(err)
	}
	return v
}

func TestRefusals(t *testing.T) {
	lib := library(t)
	setting := func(key, value string) func(*pyjson.Object) {
		return func(d *pyjson.Object) { settingsAt(d, 0).Set(key, parse(t, value)) }
	}
	for _, c := range []struct {
		kind, want string
		edit       func(doc *pyjson.Object)
	}{
		{"button", "not in the piece library", func(d *pyjson.Object) { pieceAt(d, 0).Set("kind", "rocket") }},
		{"spawn", "used twice", func(d *pyjson.Object) {
			d.Set("pieces", append(get(d, "pieces").([]any), clone(pieceAt(d, 0))))
		}},
		{"button", "at most 16 long", func(d *pyjson.Object) { pieceAt(d, 0).Set("name", "a_very_long_piece_name") }},
		{"button", "settings.colour is a colour", setting("colour", `"red"`)},
		{"button", "has no setting 'volume'", setting("volume", `1`)},
		{"button", "a button can't open", setting("press", `[{"do": "open_door", "door": "bell"}]`)},
		{"button", "needs a visitor", setting("timer_ends", `[{"do": "teleport", "spawn": "start"}]`)},
		{"button", "at most 6 steps", setting("press", "["+strings.Repeat(`{"do": "toast", "text": "x"},`, 6)+
			`{"do": "toast", "text": "x"}]`)},
		{"teleport_pad", "no spawn point 'nowhere'", setting("to", `"nowhere"`)},
		{"build_bench", "quarter turns", func(d *pyjson.Object) { pieceAt(d, 0).Set("yaw", pyjson.Int(45)) }},
		{"block_letters", "not '!'", setting("text", `"HI!"`)},
	} {
		t.Run(c.want, func(t *testing.T) {
			doc := lib.ExampleDoc(c.kind)
			c.edit(doc)
			if _, err := lib.Expand(doc, nil); err == nil || !strings.Contains(err.Error(), c.want) {
				t.Errorf("err = %v, want %q", err, c.want)
			}
		})
	}
}

func TestMinAppComesFromThePieces(t *testing.T) {
	lib := library(t)
	minApp := func(doc *pyjson.Object) any {
		logic, _ := get(expandOK(t, lib, doc).Doc, "logic").(*pyjson.Object)
		return get(logic, "min_app")
	}
	if got := minApp(lib.ExampleDoc("build_bench")); got != "0.4.0" {
		t.Errorf("build bench: %v", got)
	}
	if got := minApp(lib.ExampleDoc("sign_board")); got != nil {
		t.Errorf("sign board: %v", got)
	}
	doc := lib.ExampleDoc("coin_hunt")
	doc.Set("logic", pyjson.NewObject("min_app", "0.3.1"))
	if got := minApp(doc); got != "0.3.1" {
		t.Errorf("the space's own min_app was changed to %v", got)
	}
}

func TestNamesArePrefixedSoTwoHuntsNeverCollide(t *testing.T) {
	lib := library(t)
	doc := lib.ExampleDoc("coin_hunt")
	second := clone(pieceAt(doc, 0)).(*pyjson.Object)
	second.Set("name", "hunt2")
	doc.Set("pieces", append(get(doc, "pieces").([]any), second))
	exp := expandOK(t, lib, doc)
	var sets []string
	for _, s := range objList(get(exp.Doc, "sets")) {
		sets = append(sets, strOf(get(s.(*pyjson.Object), "name")))
	}
	if !slices.Equal(sets, []string{"hunt", "hunt2"}) {
		t.Errorf("sets %v", sets)
	}
	rules := parse(t, string(exp.Files["logic/pieces.json"])).(*pyjson.Object)
	if vars := get(rules, "player_vars").(*pyjson.Object); vars.Len() != 2 || !vars.Has("hunt_score") || !vars.Has("hunt2_score") {
		t.Errorf("player_vars %v", vars.Keys())
	}
	if hud := objList(get(get(exp.Doc, "logic").(*pyjson.Object), "hud")); len(hud) != 2 {
		t.Errorf("%d HUD stats", len(hud))
	}
}

func TestOffsetsTurnWithThePiece(t *testing.T) {
	lib := library(t)
	doc := lib.ExampleDoc("button")
	doc.Set("pieces", get(doc, "pieces").([]any)[1:]) // the door alone
	pieceAt(doc, 0).Set("yaw", pyjson.Int(90))
	at := get(pieceAt(doc, 0), "position").([]any)
	col := objList(get(expandOK(t, lib, doc).Doc, "colliders"))[0].(*pyjson.Object)
	centre := get(get(col, "box").(*pyjson.Object), "center").([]any)
	for k, want := range []any{at[0], pyjson.Float(1.25), at[2]} {
		if got, w := number(centre[k]), number(want); got != w {
			t.Errorf("the door's collider is at %v, want %v", centre, at)
		}
	}
	if yaw := number(get(col, "yaw")); yaw != 90 {
		t.Errorf("yaw %v", yaw)
	}
}

func number(v any) float64 { f, _ := pyjson.Number(v); return f }

func TestStepsBringTheirFiles(t *testing.T) {
	lib := library(t)
	exp := expandOK(t, lib, lib.ExampleDoc("button"))
	if wav := exp.Files["sounds/pieces/chime.wav"]; !strings.HasPrefix(string(wav), "RIFF") {
		t.Errorf("chime.wav is %d bytes", len(wav))
	}
	sounds := get(get(exp.Doc, "logic").(*pyjson.Object), "sounds").(*pyjson.Object)
	if f := get(get(sounds, "piece_chime").(*pyjson.Object), "file"); f != "sounds/pieces/chime.wav" {
		t.Errorf("piece_chime plays %v", f)
	}
}

func TestFontRefusesBrokenFiles(t *testing.T) {
	for _, bad := range []string{`{}`, `{"format": "webspace-block-font/1", "height": 5, "glyphs": {}}`,
		`{"format": "webspace-block-font/1", "height": 5, "glyphs": {"A": ["#"]}}`,
		`{"format": "webspace-block-font/1", "height": 1, "glyphs": {"AB": ["#"]}}`} {
		if _, err := loadFont([]byte(bad)); err == nil {
			t.Errorf("%s was taken", bad)
		}
	}
	rows := library(t).Font.rows("Hi 1")
	if len(rows) != 5 || rows[0] != "#.#.###.....#." {
		t.Errorf("rows %q", rows)
	}
}
