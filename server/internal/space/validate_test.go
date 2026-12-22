package space

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/contract"
)

// glb returns a minimal valid GLB of exactly size bytes (size >= 32): a
// header and a JSON chunk holding an empty asset, padded with spaces.
func glb(size int) []byte {
	js := []byte(`{"asset":{"version":"2.0"}}`)
	pad := size - 20 - len(js)
	if pad < 0 {
		panic("glb: size too small")
	}
	js = append(js, bytes.Repeat([]byte(" "), pad)...)
	b := make([]byte, 0, size)
	b = append(b, "glTF"...)
	b = binary.LittleEndian.AppendUint32(b, 2)
	b = binary.LittleEndian.AppendUint32(b, uint32(size))
	b = binary.LittleEndian.AppendUint32(b, uint32(len(js)))
	b = binary.LittleEndian.AppendUint32(b, 0x4E4F534A)
	return append(b, js...)
}

// glbJSON returns a GLB whose JSON chunk is js (space-padded to 4 bytes).
func glbJSON(js string) []byte {
	j := []byte(js)
	for len(j)%4 != 0 {
		j = append(j, ' ')
	}
	b := []byte("glTF")
	b = binary.LittleEndian.AppendUint32(b, 2)
	b = binary.LittleEndian.AppendUint32(b, uint32(20+len(j)))
	b = binary.LittleEndian.AppendUint32(b, uint32(len(j)))
	b = binary.LittleEndian.AppendUint32(b, 0x4E4F534A)
	return append(b, j...)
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
		map[string][]byte{"a/s.glb": glb(48)})
	if rep := mustValidate(t, dir); !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
}

func TestProblems(t *testing.T) {
	good := glb(48)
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
		{"unsupported extension", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"}}`, map[string][]byte{"s.glb": glbJSON(`{"extensionsRequired":["KHR_draco_mesh_compression"]}`)}, "KHR_draco_mesh_compression"},
		{"both scene forms", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb","mobile":{"url":"s.glb"}}}`, map[string][]byte{"s.glb": good}, "both url and per-tier"},
		{"tiered without mobile", `{"format":"webspace/1","title":"T","scene":{"desktop":{"url":"s.glb"}}}`, map[string][]byte{"s.glb": good}, "scene.mobile is missing"},
		{"chunk without id", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"chunks":[{"url":"s.glb","bounds":[[0,0,0],[1,1,1]]}]}`, map[string][]byte{"s.glb": good}, "chunks[0].id"},
		{"chunk bounds", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"chunks":[{"id":"a","url":"s.glb","bounds":[[5,0,0],[1,1,1]]}]}`, map[string][]byte{"s.glb": good}, "min is above max"},
		{"chunk missing", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"chunks":[{"id":"a","url":"c.glb","bounds":[[0,0,0],[1,1,1]]}]}`, map[string][]byte{"s.glb": good}, `chunks[0] "c.glb"`},
		{"asset origin", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"assetOrigins":["http://cdn.example.com"]}`, map[string][]byte{"s.glb": good}, "https origin"},
		{"header length", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"}}`, map[string][]byte{"s.glb": append(glb(48), 0, 0, 0, 0)}, "header says 48"},
		{"bytes mismatch", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb","bytes":99}}`, map[string][]byte{"s.glb": good}, "scene.bytes is 99"},
		{"hash mismatch", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb","sha256":"00"}}`, map[string][]byte{"s.glb": good}, "sha256 does not match"},
		{"flat bounds", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"bounds":[[0,0,0],[10,0,10]]}`, map[string][]byte{"s.glb": good}, "min is not below max on axis 1"},
		{"huge bounds", `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"bounds":[[-5000,0,0],[5000,10,10]]}`, map[string][]byte{"s.glb": good}, "more than 4096"},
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

func chunkManifest(chunks ...string) string {
	return `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"chunks":[` + strings.Join(chunks, ",") + `]}`
}

func chunkJSON(id, extra string) string {
	return `{"id":"` + id + `","url":"s.glb","bounds":[[0,0,0],[1,1,1]]` + extra + `}`
}

func TestChunkRadiiAndCovers(t *testing.T) {
	files := map[string][]byte{"s.glb": glb(48)}
	good := chunkManifest(chunkJSON("mid", `,"load":350,"free":420`), chunkJSON("near", `,"load":60,"covers":["mid"]`))
	rep := mustValidate(t, writeSpace(t, good, files))
	if !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
	if c := rep.Manifest.Chunks[1]; *c.Load != 60 || c.Free != nil || len(c.Covers) != 1 {
		t.Errorf("chunk %+v", c)
	}
	cases := []struct{ name, manifest, want string }{
		{"zero load", chunkManifest(chunkJSON("a", `,"load":0`)), "load must be a number from 1"},
		{"huge free", chunkManifest(chunkJSON("a", `,"free":20000`)), "free must be a number from 1"},
		{"free below load", chunkManifest(chunkJSON("a", `,"load":100,"free":50`)), "free must be at least load"},
		{"self", chunkManifest(chunkJSON("a", `,"covers":["a"]`)), "names the chunk itself"},
		{"unknown", chunkManifest(chunkJSON("a", `,"covers":["ghost"]`)), `unknown chunk "ghost"`},
		{"twice", chunkManifest(chunkJSON("a", `,"covers":["b","b"]`), chunkJSON("b", "")), `names "b" twice`},
		{"loop", chunkManifest(chunkJSON("a", `,"covers":["b"]`), chunkJSON("b", `,"covers":["c"]`), chunkJSON("c", `,"covers":["a"]`)), "loop back"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			wantProblem(t, mustValidate(t, writeSpace(t, c.manifest, files)), c.want)
		})
	}
}

func TestManifestSizeCap(t *testing.T) {
	big := `{"format":"webspace/1","title":"` + strings.Repeat("x", contract.MaxManifestBytes) + `"}`
	wantProblem(t, mustValidate(t, writeSpace(t, big, nil)), "larger than")
}

func TestSymlinkEscapeRefused(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symlinks need extra privileges on Windows")
	}
	outside := t.TempDir()
	if err := os.WriteFile(filepath.Join(outside, "s.glb"), glb(48), 0o644); err != nil {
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

// overBudget is a scene whose JSON claims 400k triangles in one primitive and
// 250 draw calls: over the mobile budget, inside the desktop one.
func overBudget() []byte {
	var nodes, roots []string
	for i := 0; i < 250; i++ {
		nodes = append(nodes, `{"mesh":1}`)
		roots = append(roots, fmt.Sprint(i+1))
	}
	nodes = append([]string{`{"mesh":0}`}, nodes...)
	js := `{"scenes":[{"nodes":[0,` + strings.Join(roots, ",") + `]}],"nodes":[` + strings.Join(nodes, ",") + `],
	"meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1}]},{"primitives":[{"attributes":{"POSITION":0}}]}],
	"accessors":[{"count":3},{"count":1200000}]}`
	return glbJSON(js)
}

func TestValidatorRejectsOverBudgetScene(t *testing.T) {
	dir := writeSpace(t, `{"format":"webspace/1","title":"Big","scene":{"url":"s.glb"}}`,
		map[string][]byte{"s.glb": overBudget()})
	rep := mustValidate(t, dir)
	wantProblem(t, rep, "over the mobile budget: triangles 400250 > 300000")
	wantProblem(t, rep, "draw calls 251 > 200")
	if len(rep.Budgets) != 1 || rep.Budgets[0].Stats.DrawCalls != 251 {
		t.Errorf("budgets %+v", rep.Budgets)
	}
}

func TestDesktopTierAllowsBiggerScene(t *testing.T) {
	dir := writeSpace(t, `{"format":"webspace/1","title":"Tiered","scene":{"mobile":{"url":"m.glb"},"desktop":{"url":"d.glb"}}}`,
		map[string][]byte{"m.glb": glb(48), "d.glb": overBudget()})
	rep := mustValidate(t, dir)
	if !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
	if len(rep.Budgets) != 2 || rep.Budgets[1].Tier.Name != "desktop" {
		t.Errorf("budgets %+v", rep.Budgets)
	}
}

func TestValidateListsAuthorFiles(t *testing.T) {
	dir := writeSpace(t, `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"}}`,
		map[string][]byte{
			"s.glb":             glb(64),
			"generate.py":       []byte("x"),
			"voxspace.json":     []byte("{}"),
			"voxels/ground.vox": []byte("x"),
		})
	rep := mustValidate(t, dir)
	found := false
	for _, n := range rep.Notes {
		if strings.HasPrefix(n, "not served (author files): ") &&
			strings.Contains(n, "generate.py") && strings.Contains(n, "voxels/ground.vox") {
			found = true
		}
	}
	if !found {
		t.Fatalf("notes %q, want the author files listed", rep.Notes)
	}
}

// The installed app loads such files anyway, so an author would only hear of
// it from visitors in a browser.
func TestValidateNamesHostsThatMustAllowBrowsers(t *testing.T) {
	dir := writeSpace(t, `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"assetOrigins":["https://cdn.example.com"]}`,
		map[string][]byte{"s.glb": glb(64)})
	rep := mustValidate(t, dir)
	if !rep.OK() || !strings.Contains(strings.Join(rep.Notes, "\n"), "Access-Control-Allow-Origin): check https://cdn.example.com") {
		t.Fatalf("problems %q, notes %q", rep.Problems, rep.Notes)
	}
}
