package voxbuild

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// testdata is written by tools/gltfgen/parity_fixtures.py: small sources
// with the kit's builds, its colour table and its check messages.

func TestFixturesBuildLikeTheKit(t *testing.T) {
	for _, name := range []string{"neon", "open"} {
		t.Run(name, func(t *testing.T) {
			dir := filepath.Join("testdata", name)
			want, err := os.ReadFile(filepath.Join(dir, "expected.glb"))
			if err != nil {
				t.Fatal(err)
			}
			sp, err := Build(dir)
			if err != nil {
				t.Fatal(err)
			}
			got, err := sp.SceneGLB()
			if err != nil {
				t.Fatal(err)
			}
			if !bytes.Equal(got, want) {
				t.Fatalf("scene.glb differs from the kit's (%d vs %d bytes): %s", len(got), len(want),
					firstDifference(got, want))
			}
		})
	}
}

type kitFixture struct {
	SRGB     []string
	Messages []struct {
		What    string
		Doc     json.RawMessage
		Message string
	}
}

func loadKit(t *testing.T) kitFixture {
	t.Helper()
	data, err := os.ReadFile("testdata/kit.json")
	if err != nil {
		t.Fatal(err)
	}
	var k kitFixture
	if err := json.Unmarshal(data, &k); err != nil {
		t.Fatal(err)
	}
	return k
}

func TestColoursLikeTheKit(t *testing.T) {
	k := loadKit(t)
	if len(k.SRGB) != 256 {
		t.Fatalf("%d colours", len(k.SRGB))
	}
	for c, hex := range k.SRGB {
		want, _ := strconv.ParseFloat(hex, 64)
		if srgbTable[c] != want {
			t.Errorf("srgb_to_linear(%d) = %v, kit %v", c, srgbTable[c], want)
		}
	}
}

func TestCheckMessagesLikeTheKit(t *testing.T) {
	k := loadKit(t)
	for _, c := range k.Messages {
		doc, err := pyjson.Parse(c.Doc)
		if err != nil {
			t.Fatalf("%s: %v", c.What, err)
		}
		_, err = Check(doc)
		if err == nil {
			t.Errorf("%s: Check took it (kit: %s)", c.What, c.Message)
		} else if err.Error() != c.Message {
			t.Errorf("%s:\n got  %s\n kit  %s", c.What, err, c.Message)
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
