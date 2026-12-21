package main

import (
	"bytes"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// copyFixture copies a voxel builder fixture source (without the kit's
// expected/ builds) into a temporary folder named after it.
func copyFixture(t *testing.T, name string) string {
	t.Helper()
	src := filepath.Join("..", "..", "internal", "voxbuild", "testdata", name)
	dst := filepath.Join(t.TempDir(), name)
	err := filepath.WalkDir(src, func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(src, p)
		if d.IsDir() {
			if rel == "expected" {
				return filepath.SkipDir
			}
			return os.MkdirAll(filepath.Join(dst, rel), 0o755)
		}
		data, err := os.ReadFile(p)
		if err != nil {
			return err
		}
		return os.WriteFile(filepath.Join(dst, rel), data, 0o644)
	})
	if err != nil {
		t.Fatal(err)
	}
	return dst
}

func TestBuildCommandWritesWhatTheKitWrites(t *testing.T) {
	dir := copyFixture(t, "open")
	var out, errb bytes.Buffer
	if code := run([]string{"build", dir}, &out, &errb); code != 0 {
		t.Fatalf("build = %d\n%s%s", code, out.String(), errb.String())
	}
	for _, rel := range []string{"scene.glb", "space.json", "logic.json", "logic/nav.json"} {
		got, err := os.ReadFile(filepath.Join(dir, filepath.FromSlash(rel)))
		if err != nil {
			t.Fatal(err)
		}
		want, err := os.ReadFile(filepath.Join("..", "..", "internal", "voxbuild", "testdata", "open", "expected", filepath.FromSlash(rel)))
		if err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(got, want) {
			t.Errorf("%s differs from the kit's build", rel)
		}
	}
	if !strings.Contains(out.String(), "ok   "+dir) {
		t.Errorf("the build is not validated:\n%s", out.String())
	}

	out.Reset()
	errb.Reset()
	if code := run([]string{"build", dir, "--check"}, &out, &errb); code != 0 {
		t.Fatalf("--check on a fresh build = %d\n%s", code, errb.String())
	}
	if err := os.WriteFile(filepath.Join(dir, "space.json"), []byte("{}\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	errb.Reset()
	if code := run([]string{"build", "--check", dir}, &out, &errb); code != 1 || !strings.Contains(errb.String(), "stale space.json") {
		t.Fatalf("--check on a stale space.json = %d: %s", code, errb.String())
	}
	if data, _ := os.ReadFile(filepath.Join(dir, "space.json")); string(data) != "{}\n" {
		t.Error("--check rewrote the committed space.json")
	}
}

func TestBuildCommandOut(t *testing.T) {
	dir := copyFixture(t, "logic")
	out := filepath.Join(t.TempDir(), "logic")
	var o, e bytes.Buffer
	// The fixture's hen NPC names a model it does not have: built, then refused by validate.
	if code := run([]string{"build", "--out", out, dir}, &o, &e); code != 1 || !strings.Contains(e.String(), "FAIL "+out) {
		t.Fatalf("build --out = %d\n%s%s", code, o.String(), e.String())
	}
	for _, rel := range []string{"scene.glb", "space.json", "rules/logic.json", "logic/nav.json", "sets/plots/leafy.glb",
		"blueprints/hut.vox", "blueprints/thumbs/hut.png", "canvases/start.vox", "thumbnail.png"} {
		if _, err := os.Stat(filepath.Join(out, filepath.FromSlash(rel))); err != nil {
			t.Errorf("--out lacks %s", rel)
		}
	}
	for _, rel := range []string{"voxspace.json", "voxels/world.vox", "sets/plots/leafy.vox"} {
		if _, err := os.Stat(filepath.Join(out, filepath.FromSlash(rel))); err == nil {
			t.Errorf("--out copied the source file %s", rel)
		}
	}
	if _, err := os.Stat(filepath.Join(dir, "scene.glb")); err == nil {
		t.Error("--out wrote into the source folder")
	}
	glb, _ := os.ReadFile(filepath.Join(out, "sets", "plots", "bare.glb"))
	if err := os.MkdirAll(filepath.Join(dir, "npcs"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "npcs", "hen.glb"), glb, 0o644); err != nil {
		t.Fatal(err)
	}
	o.Reset()
	e.Reset()
	if code := run([]string{"build", "--out", out, dir}, &o, &e); code != 0 {
		t.Fatalf("build --out over an earlier build = %d\n%s%s", code, o.String(), e.String())
	}

	// --check compares with what is in the --out folder and leaves it alone.
	if code := run([]string{"build", "--check", "--out", out, dir}, &o, &e); code != 0 {
		t.Fatalf("--check --out on a fresh build = %d\n%s", code, e.String())
	}
	thumb := filepath.Join(out, "thumbnail.png")
	if err := os.WriteFile(thumb, []byte("other"), 0o644); err != nil {
		t.Fatal(err)
	}
	e.Reset()
	if code := run([]string{"build", "--check", "--out", out, dir}, &o, &e); code != 1 || !strings.Contains(e.String(), "stale thumbnail.png") {
		t.Fatalf("--check --out on a changed copy = %d: %s", code, e.String())
	}
	if data, _ := os.ReadFile(thumb); string(data) != "other" {
		t.Error("--check rewrote a file that differs")
	}

	busy := t.TempDir()
	if err := os.WriteFile(filepath.Join(busy, "notes.txt"), []byte("mine"), 0o644); err != nil {
		t.Fatal(err)
	}
	e.Reset()
	if code := run([]string{"build", "--out", busy, dir}, &o, &e); code != 1 || !strings.Contains(e.String(), "not empty") {
		t.Fatalf("build --out into an unrelated folder = %d: %s", code, e.String())
	}
	if err := os.WriteFile(filepath.Join(busy, "generate.py"), nil, 0o644); err != nil {
		t.Fatal(err)
	}
	if code := run([]string{"build", "--out", busy, dir}, &o, &e); code != 0 {
		t.Fatalf("build --out beside a generator = %d: %s", code, e.String())
	}
}

func TestBuildCommandRefuses(t *testing.T) {
	var o, e bytes.Buffer
	for _, args := range [][]string{{"build"}, {"build", "--out", "x", "a", "b"}} {
		if code := run(args, &o, &e); code != 2 {
			t.Errorf("%v = %d, want 2", args, code)
		}
	}
	dir := copyFixture(t, "open")
	if err := os.Remove(filepath.Join(dir, "voxels", "world.vox")); err != nil {
		t.Fatal(err)
	}
	e.Reset()
	if code := run([]string{"build", dir}, &o, &e); code != 1 || !strings.Contains(e.String(), "voxels/world.vox not found") {
		t.Fatalf("build of a source missing its layer = %d: %s", code, e.String())
	}
}
