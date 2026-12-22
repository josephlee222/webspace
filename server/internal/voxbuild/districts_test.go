package voxbuild

import (
	"bytes"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// districtsSource copies the districts fixture: a base scene and the
// districts east_far, east (covers east_far) and west.
func districtsSource(t *testing.T) string {
	t.Helper()
	return copySource(t, filepath.Join("testdata", "districts"), "districts")
}

func buildInto(t *testing.T, dir, out string) *Result {
	t.Helper()
	sp, err := Build(dir)
	if err != nil {
		t.Fatal(err)
	}
	res, err := sp.Write(out, false)
	if err != nil {
		t.Fatal(err)
	}
	return res
}

func TestEdgeWallsGoRoundTheDistricts(t *testing.T) {
	sp, err := Build(districtsSource(t))
	if err != nil {
		t.Fatal(err)
	}
	built, err := sp.buildDistricts("test")
	if err != nil {
		t.Fatal(err)
	}
	sp.Scene.addBuilt(built)
	for _, w := range sp.Scene.edgeWalls() {
		if w.name == "east" && w.t[0] < 12 || w.name == "west" && w.t[0] > -12 {
			t.Errorf("the %s wall stands at x %g, inside the districts", w.name, w.t[0])
		}
	}
	if len(sp.Scene.hulls) != 1 || len(sp.Scene.farHulls) != 1 {
		t.Errorf("hulls: %d of the base scene, %d of the districts", len(sp.Scene.hulls), len(sp.Scene.farHulls))
	}
}

func TestDistrictsOneAtATimeAreTheSameBytes(t *testing.T) {
	dir := districtsSource(t)
	many, one := t.TempDir(), t.TempDir()
	buildInto(t, dir, many)
	before := runtime.GOMAXPROCS(1)
	defer runtime.GOMAXPROCS(before)
	buildInto(t, dir, one)
	for _, id := range []string{"east_far", "east", "west"} {
		rel := filepath.Join("districts", id+".glb")
		a, err1 := os.ReadFile(filepath.Join(many, rel))
		b, err2 := os.ReadFile(filepath.Join(one, rel))
		if err1 != nil || err2 != nil || !bytes.Equal(a, b) {
			t.Errorf("%s differs (%v, %v)", rel, err1, err2)
		}
	}
}

func TestARemovedDistrictLosesItsFile(t *testing.T) {
	dir, out := districtsSource(t), t.TempDir()
	buildInto(t, dir, out)
	editSource(t, dir, func(doc *pyjson.Object) { doc.Set("districts", get(doc, "districts").([]any)[:2]) })
	buildInto(t, dir, out)
	if _, err := os.Stat(filepath.Join(out, "districts", "west.glb")); !os.IsNotExist(err) {
		t.Errorf("west.glb is still there (%v)", err)
	}
	if _, err := os.Stat(filepath.Join(out, "districts", "east.glb")); err != nil {
		t.Error(err)
	}
}

func TestDistrictSourcesAreNotServed(t *testing.T) {
	sp, err := Build(districtsSource(t))
	if err != nil {
		t.Fatal(err)
	}
	out := t.TempDir()
	if _, err := sp.CopySource(out, false); err != nil {
		t.Fatal(err)
	}
	_ = filepath.Walk(out, func(p string, info os.FileInfo, err error) error {
		if err == nil && !info.IsDir() && (strings.HasSuffix(p, ".vox") || info.Name() == Source) {
			t.Errorf("copied %s", p)
		}
		return nil
	})
}

func TestDistrictRefusals(t *testing.T) {
	east := func(edit func(doc *pyjson.Object)) func(*testing.T, string) {
		return func(t *testing.T, dir string) { editSource(t, filepath.Join(dir, "districts", "east"), edit) }
	}
	cases := []struct {
		name, want string
		edit       func(t *testing.T, dir string)
	}{
		{"holds a spawn", "district east: spawns belongs in the base voxspace.json (a district holds only materials, ",
			east(func(doc *pyjson.Object) {
				doc.Set("spawns", []any{pyjson.NewObject("name", "s", "position", floats(0, 0, 0))})
			})},
		{"bad field", "district east: budget must be an object", east(func(doc *pyjson.Object) { doc.Set("budget", "big") })},
		{"over budget", "districts: district east: 104 triangles, outside the 1-5 budget",
			east(func(doc *pyjson.Object) { doc.Set("budget", pyjson.NewObject("triangles", pyjson.Int(5))) })},
		{"missing layer", "district east: layer tile: voxels/tile.vox not found", func(t *testing.T, dir string) {
			if err := os.Remove(filepath.Join(dir, "districts", "east", "voxels", "tile.vox")); err != nil {
				t.Fatal(err)
			}
		}},
		{"chunks too", "a space lists its chunks or has districts, not both", func(t *testing.T, dir string) {
			editSource(t, dir, func(doc *pyjson.Object) { get(doc, "manifest").(*pyjson.Object).Set("chunks", []any{}) })
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			dir, out := districtsSource(t), t.TempDir()
			c.edit(t, dir)
			sp, err := Build(dir)
			if err == nil {
				_, err = sp.Write(out, false)
			}
			if err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("err = %v, want %q", err, c.want)
			}
			if files, _ := os.ReadDir(out); len(files) > 0 {
				t.Errorf("a refused build wrote %s", files[0].Name())
			}
		})
	}
}
