package space

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

// glb returns a minimal GLB byte string: a valid header and some padding.
func glb(size int) []byte {
	b := make([]byte, size)
	copy(b, "glTF")
	binary.LittleEndian.PutUint32(b[4:], 2)
	binary.LittleEndian.PutUint32(b[8:], uint32(size))
	return b
}

func writeSpace(t *testing.T, manifest string, files map[string][]byte) string {
	t.Helper()
	dir := t.TempDir()
	if manifest != "" {
		if err := os.WriteFile(filepath.Join(dir, ManifestName), []byte(manifest), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	for name, data := range files {
		p := filepath.Join(dir, filepath.FromSlash(name))
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, data, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	return dir
}

func sum(b []byte) string {
	s := sha256.Sum256(b)
	return hex.EncodeToString(s[:])
}

func mustValidate(t *testing.T, dir string) *Report {
	t.Helper()
	rep, err := Validate(dir)
	if err != nil {
		t.Fatalf("Validate: %v", err)
	}
	return rep
}

func wantProblem(t *testing.T, rep *Report, substr string) {
	t.Helper()
	for _, p := range rep.Problems {
		if strings.Contains(p, substr) {
			return
		}
	}
	t.Errorf("no problem containing %q; got %q", substr, rep.Problems)
}

func TestValidSpace(t *testing.T) {
	scene := glb(64)
	dir := writeSpace(t, fmt.Sprintf(`{"format":"webspace/1","title":"T","scene":{"url":"scene.glb","sha256":%q,"bytes":64},"future":1}`,
		sum(scene)), map[string][]byte{"scene.glb": scene})
	rep := mustValidate(t, dir)
	if !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
	if rep.SceneBytes != 64 || rep.Manifest.Title != "T" {
		t.Errorf("report %+v", rep)
	}
}

func TestMinimalManifestNeedsNoHashes(t *testing.T) {
	dir := writeSpace(t, `{"format":"webspace/1","title":"T","scene":{"url":"./a/s.glb"}}`,
		map[string][]byte{"a/s.glb": glb(20)})
	if rep := mustValidate(t, dir); !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
}

func TestProblems(t *testing.T) {
	good := glb(32)
	cases := []struct {
		name, manifest string
		files          map[string][]byte
		want           string
	}{
		{"no manifest", "", nil, "space.json"},
		{"bad json", `{"format":`, nil, "invalid JSON"},
		{"trailing json", `{"format":"webspace/1"} {}`, nil, "data after"},
		{"wrong format", `{"format":"webspace/9","title":"T","scene":{"url":"s.glb"}}`, map[string][]byte{"s.glb": good}, "format is"},
		{"no title", `{"format":"webspace/1","scene":{"url":"s.glb"}}`, map[string][]byte{"s.glb": good}, "title is missing"},
		{"no scene", `{"format":"webspace/1","title":"T"}`, nil, "scene.url is missing"},
		{"missing file", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"}}`, nil, `scene "s.glb"`},
		{"escape", `{"format":"webspace/1","title":"T","scene":{"url":"../s.glb"}}`, nil, "outside the space folder"},
		{"absolute path", `{"format":"webspace/1","title":"T","scene":{"url":"/s.glb"}}`, nil, "relative path"},
		{"other origin", `{"format":"webspace/1","title":"T","scene":{"url":"https://x.example/s.glb"}}`, nil, "relative URL"},
		{"not glb", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"}}`, map[string][]byte{"s.glb": []byte("hello, this is not a glb")}, "bad magic"},
		{"short", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"}}`, map[string][]byte{"s.glb": []byte("glTF")}, "too short"},
		{"header length", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"}}`, map[string][]byte{"s.glb": append(glb(32), 0, 0, 0, 0)}, "header says 32"},
		{"bytes mismatch", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb","bytes":99}}`, map[string][]byte{"s.glb": good}, "scene.bytes is 99"},
		{"hash mismatch", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb","sha256":"00"}}`, map[string][]byte{"s.glb": good}, "sha256 does not match"},
		{"thumbnail missing", `{"format":"webspace/1","title":"T","thumbnail":"t.webp","scene":{"url":"s.glb"}}`, map[string][]byte{"s.glb": good}, "thumbnail"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			rep := mustValidate(t, writeSpace(t, c.manifest, c.files))
			if rep.OK() {
				t.Fatal("expected problems")
			}
			wantProblem(t, rep, c.want)
		})
	}
}

func TestManifestSizeCap(t *testing.T) {
	big := `{"format":"webspace/1","title":"` + strings.Repeat("x", MaxManifestBytes) + `"}`
	wantProblem(t, mustValidate(t, writeSpace(t, big, nil)), "larger than")
}

func TestSymlinkEscapeRefused(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symlinks need extra privileges on Windows")
	}
	outside := t.TempDir()
	if err := os.WriteFile(filepath.Join(outside, "s.glb"), glb(16), 0o644); err != nil {
		t.Fatal(err)
	}
	dir := writeSpace(t, `{"format":"webspace/1","title":"T","scene":{"url":"link/s.glb"}}`, nil)
	if err := os.Symlink(outside, filepath.Join(dir, "link")); err != nil {
		t.Fatal(err)
	}
	if mustValidate(t, dir).OK() {
		t.Fatal("symlink out of the space folder was followed")
	}
}

func TestMissingFolderIsAnError(t *testing.T) {
	if _, err := Validate(filepath.Join(t.TempDir(), "nope")); err == nil {
		t.Fatal("expected an error")
	}
}

// TestPlazaSample validates the real sample when it has been generated
// (python3 samples/plaza/generate.py). CI generates it before go test.
func TestPlazaSample(t *testing.T) {
	dir := filepath.Join("..", "..", "..", "samples", "plaza")
	if _, err := os.Stat(filepath.Join(dir, "scene.glb")); err != nil {
		t.Skip("samples/plaza/scene.glb not generated")
	}
	rep := mustValidate(t, dir)
	if !rep.OK() {
		t.Fatalf("plaza: %q", rep.Problems)
	}
}
