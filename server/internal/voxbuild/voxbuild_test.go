package voxbuild

import (
	"bytes"
	"encoding/json"
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/pieces"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// srgbTable is spelled out because math.Pow's last bit differs between
// machines; it must still be the sRGB curve.
func TestColourTableIsTheSRGBCurve(t *testing.T) {
	for c, got := range srgbTable {
		x := float64(c) / 255
		want := x / 12.92
		if x > 0.04045 {
			want = math.Pow((x+0.055)/1.055, 2.4)
		}
		if math.Abs(got-want) > 1e-15 {
			t.Errorf("srgbTable[%d] = %v, want %v", c, got, want)
		}
	}
}

// messageCase is a broken source and what Check says about it
// (testdata/messages.json, game_messages.json). -update rewrites the messages; add a case with
// an empty message and run it once.
type messageCase struct {
	What    string          `json:"what"`
	Doc     json.RawMessage `json:"doc"`
	Message string          `json:"message"`
}

func TestCheckMessages(t *testing.T) {
	checkMessages(t, "testdata/messages.json", func(doc *pyjson.Object) error {
		_, err := Check(doc)
		return err
	})
}

// TestGameMessages: what a creator reads when a game's teams, rounds or rules
// don't fit together. Pieces and games turn into rules before Check.
func TestGameMessages(t *testing.T) {
	lib, err := pieces.Default()
	if err != nil {
		t.Fatal(err)
	}
	checkMessages(t, "testdata/game_messages.json", func(doc *pyjson.Object) error {
		_, err := lib.Expand(doc, nil)
		return err
	})
}

func checkMessages(t *testing.T, path string, check func(doc *pyjson.Object) error) {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var cases []messageCase
	if err := json.Unmarshal(data, &cases); err != nil {
		t.Fatal(err)
	}
	var lines []string
	for _, c := range cases {
		v, err := pyjson.Parse(c.Doc)
		if err != nil {
			t.Fatalf("%s: %v", c.What, err)
		}
		err = check(v.(*pyjson.Object))
		if err == nil {
			t.Errorf("%s: it was taken (want: %s)", c.What, c.Message)
			continue
		}
		if !*update && err.Error() != c.Message {
			t.Errorf("%s:\n got  %s\n want %s", c.What, err, c.Message)
		}
		c.Message = err.Error()
		var line bytes.Buffer
		enc := json.NewEncoder(&line)
		enc.SetEscapeHTML(false)
		if err := enc.Encode(c); err != nil {
			t.Fatal(err)
		}
		lines = append(lines, strings.TrimSpace(line.String()))
	}
	if *update && !t.Failed() {
		if err := os.WriteFile(path, []byte("[\n"+strings.Join(lines, ",\n")+"\n]\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
}

func TestGrainIsThePNG(t *testing.T) {
	if !bytes.HasPrefix(grainPNG, []byte("\x89PNG\r\n\x1a\n")) {
		t.Fatal("voxel_grain.png is not a PNG")
	}
}

// copySource copies a fixture source into a temporary folder named name.
func copySource(t *testing.T, from, name string) string {
	t.Helper()
	dir := filepath.Join(t.TempDir(), name)
	err := filepath.Walk(from, func(p string, info os.FileInfo, err error) error {
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(from, p)
		if info.IsDir() {
			return os.MkdirAll(filepath.Join(dir, rel), 0o755)
		}
		data, err := os.ReadFile(p)
		if err != nil {
			return err
		}
		return os.WriteFile(filepath.Join(dir, rel), data, 0o644)
	})
	if err != nil {
		t.Fatal(err)
	}
	return dir
}

func editSource(t *testing.T, dir string, edit func(doc *pyjson.Object)) {
	t.Helper()
	p := filepath.Join(dir, Source)
	data, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	v, err := pyjson.Parse(data)
	if err != nil {
		t.Fatal(err)
	}
	edit(v.(*pyjson.Object))
	if err := os.WriteFile(p, pyjson.Indent(v, 2), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestBuildRefuses(t *testing.T) {
	cases := []struct {
		name, want string
		edit       func(doc *pyjson.Object, dir string)
	}{
		{"missing vox", "layer world: voxels/world.vox not found", func(doc *pyjson.Object, dir string) {
			os.Remove(filepath.Join(dir, "voxels", "world.vox"))
		}},
		{"not vox", "voxels/world.vox: not a .vox file", func(doc *pyjson.Object, dir string) {
			os.WriteFile(filepath.Join(dir, "voxels", "world.vox"), []byte("hello, this is not a vox file"), 0o644)
		}},
		{"too small", "voxels/world.vox: cubes reach from", func(doc *pyjson.Object, dir string) {
			l := get(doc, "layers").([]any)[0].(*pyjson.Object)
			get(l, "bounds").(*pyjson.Object).Set("hi", []any{pyjson.Float(12), pyjson.Float(0), pyjson.Float(22)})
		}},
		{"off grid", "is not a whole number of", func(doc *pyjson.Object, dir string) {
			l := get(doc, "layers").([]any)[0].(*pyjson.Object)
			l.Set("origin", []any{pyjson.Float(0.1), pyjson.Float(0), pyjson.Float(0)})
		}},
		{"far before near", "world: visible_until must be greater than visible_from",
			func(doc *pyjson.Object, dir string) {
				l := get(doc, "layers").([]any)[0].(*pyjson.Object)
				l.Set("visible_from", pyjson.Int(10))
				l.Set("visible_until", pyjson.Int(5))
			}},
		{"missing canvas blocks", "canvas bench: canvases/bench.vox not found", func(doc *pyjson.Object, dir string) {
			doc.Set("canvases", []any{pyjson.NewObject("name", "bench", "position", floats(0, 0, 0),
				"size", []any{pyjson.Int(4), pyjson.Int(4), pyjson.Int(4)}, "voxel", pyjson.Float(0.25),
				"palette", []any{"#ffffff"}, "initial", "canvases/bench.vox")})
		}},
		{"missing district", "district market: ", func(doc *pyjson.Object, dir string) {
			doc.Set("districts", []any{pyjson.NewObject("id", "market", "folder", "districts/market")})
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			dir := copySource(t, filepath.Join("testdata", "open"), "open")
			editSource(t, dir, func(doc *pyjson.Object) { c.edit(doc, dir) })
			_, err := Build(dir)
			if err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("err = %v, want %q", err, c.want)
			}
		})
	}
}

func TestSceneIsNamedAfterItsFolder(t *testing.T) {
	dir := copySource(t, filepath.Join("testdata", "open"), "renamed")
	sp, err := Build(dir)
	if err != nil {
		t.Fatal(err)
	}
	glb, err := sp.SceneGLB()
	if err != nil {
		t.Fatal(err)
	}
	js := string(glbJSON(glb))
	if !strings.Contains(js, `"generator":"webspace voxspace renamed"`) || !strings.Contains(js, `"name":"renamed"`) {
		t.Fatalf("scene not named after its folder: %.200s", js)
	}
}

func TestAutoBoxesCoverEveryCellOnce(t *testing.T) {
	shape := [3]int{5, 3, 4}
	occ := make([]bool, 60)
	for i := range occ {
		occ[i] = (i*7)%5 != 0
	}
	want := append([]bool(nil), occ...)
	covered := make([]int, 60)
	for _, b := range autoBoxes(append([]bool(nil), occ...), shape) {
		for x := b[0][0]; x < b[1][0]; x++ {
			for y := b[0][1]; y < b[1][1]; y++ {
				for z := b[0][2]; z < b[1][2]; z++ {
					covered[(x*3+y)*4+z]++
				}
			}
		}
	}
	for i := range occ {
		if (covered[i] == 1) != want[i] || covered[i] > 1 {
			t.Fatalf("cell %d covered %d times, filled %v", i, covered[i], want[i])
		}
	}
}

func TestWriteRefuses(t *testing.T) {
	light := func(name string, shadow bool) *pyjson.Object {
		return pyjson.NewObject("name", name, "type", "spot", "position", floats(12.5, 1, 22), "range", pyjson.Float(8),
			"shadow", shadow)
	}
	cases := []struct {
		name, want string
		edit       func(doc *pyjson.Object)
	}{
		{"a spawn named like a layer", "the name 'world' is used 2 times", func(doc *pyjson.Object) {
			doc.Set("spawns", []any{pyjson.NewObject("name", "world", "position", floats(12, 1, 22))})
		}},
		{"triangles", "open: 84 triangles, outside the 1-50 budget", func(doc *pyjson.Object) {
			doc.Set("budget", pyjson.NewObject("triangles", pyjson.Float(50.9)))
		}},
		{"lights on a mesh", "is reached by 9 spot lights (at most 8", func(doc *pyjson.Object) {
			var ls []any
			for i := range 9 {
				ls = append(ls, light("l"+strconv.Itoa(i), false))
			}
			doc.Set("lights", ls)
		}},
		{"shadows", "open: 3 lights cast shadows (a, b, c); at most 2", func(doc *pyjson.Object) {
			doc.Set("lights", []any{light("a", true), light("b", true), light("c", true)})
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			dir := copySource(t, filepath.Join("testdata", "open"), "open")
			editSource(t, dir, c.edit)
			sp, err := Build(dir)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := sp.Write(dir, false); err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("err = %v, want %q", err, c.want)
			}
			if _, err := os.Stat(filepath.Join(dir, "scene.glb")); err == nil {
				t.Error("a build over budget wrote scene.glb")
			}
		})
	}
}

func TestThumbnailsFollowTheBlueprints(t *testing.T) {
	dir := t.TempDir()
	hut, err := os.ReadFile(filepath.Join("testdata", "logic", "blueprints", "hut.vox"))
	if err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(dir, "blueprints"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "blueprints", "hut.vox"), hut, 0o644); err != nil {
		t.Fatal(err)
	}
	if got, err := Thumbnails(dir, false); err != nil || strings.Join(got, ",") != "blueprints/thumbs/hut.png" {
		t.Fatalf("first run = %v, %v", got, err)
	}
	if got, _ := Thumbnails(dir, false); len(got) != 0 {
		t.Errorf("an up-to-date picture was written again: %v", got)
	}
	other, _ := os.ReadFile(filepath.Join("testdata", "logic", "expected", "blueprints", "thumbs", "hut.png"))
	_ = os.WriteFile(filepath.Join(dir, "blueprints", "thumbs", "hut.png"), other, 0o644)
	if got, _ := Thumbnails(dir, false); len(got) != 0 {
		t.Errorf("a picture with the same pixels in other bytes was written again: %v", got)
	}
	_ = os.Remove(filepath.Join(dir, "blueprints", "hut.vox"))
	if got, _ := Thumbnails(dir, false); strings.Join(got, ",") != "blueprints/thumbs/hut.png" {
		t.Errorf("a gone blueprint's picture stayed: %v", got)
	}
	if got, err := Thumbnails(t.TempDir(), false); err != nil || len(got) != 0 {
		t.Errorf("no blueprints folder = %v, %v", got, err)
	}
}

func TestAnEmptyNavFile(t *testing.T) {
	want := "{\n  \"points\": [\n    \n  ],\n  \"links\": [\n    \n  ]\n}\n"
	if got := string((&NavGraph{}).Text()); got != want {
		t.Errorf("got %q", got)
	}
	g, err := NewScene("x").navGenerate(nil)
	if err != nil || len(g.Points) != 0 {
		t.Errorf("no colliders = %v, %v", g, err)
	}
}
