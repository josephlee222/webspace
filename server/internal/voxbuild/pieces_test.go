package voxbuild

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/pieces"
	"github.com/josephlee222/webspace/server/internal/pyjson"
	"github.com/josephlee222/webspace/server/internal/voxfile"
)

// pieceTests holds a wsd logic test per piece (0.4.0 M22.17).
const pieceTests = "../../../tools/gltfgen/piece_library/tests"

// exampleSpace writes a piece template's example source (pieces.ExampleDoc,
// on a 32 m ground) into a new folder.
func exampleSpace(t *testing.T, lib *pieces.Library, kind string) string {
	t.Helper()
	dir := filepath.Join(t.TempDir(), kind)
	if err := os.MkdirAll(filepath.Join(dir, "voxels"), 0o755); err != nil {
		t.Fatal(err)
	}
	// The ground: 64 x 64 cubes of 0.5 m, one high, from (-16, -0.5, -16).
	w := &voxfile.World{Size: [3]int{64, 64, 1}, Corner: [3]int{-32, -32, -1}, Cells: bytes.Repeat([]byte{1}, 64*64)}
	w.Palette[0] = [4]uint8{92, 154, 72, 255}
	if err := os.WriteFile(filepath.Join(dir, "voxels", "ground.vox"), voxfile.Write(w), 0o644); err != nil {
		t.Fatal(err)
	}
	doc := append(pyjson.Indent(lib.ExampleDoc(kind), 2), '\n')
	if err := os.WriteFile(filepath.Join(dir, Source), doc, 0o644); err != nil {
		t.Fatal(err)
	}
	return dir
}

// TestPieceLogicTests builds each piece's example with wsd and plays its
// logic test (piece_library/tests/<kind>.json) against the rules.
func TestPieceLogicTests(t *testing.T) {
	lib, err := pieces.Default()
	if err != nil {
		t.Fatal(err)
	}
	scripts, _ := filepath.Glob(filepath.Join(pieceTests, "*.json"))
	if len(scripts) < 17 {
		t.Fatalf("%d piece logic tests", len(scripts))
	}
	for _, script := range scripts {
		kind := strings.TrimSuffix(filepath.Base(script), ".json")
		t.Run(kind, func(t *testing.T) {
			if _, ok := lib.Templates[kind]; !ok {
				t.Fatalf("no piece %s", kind)
			}
			dir := exampleSpace(t, lib, kind)
			sp, err := Build(dir)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := sp.Write(dir, false); err != nil {
				t.Fatal(err)
			}
			p, problems := logic.Load(os.DirFS(dir), "logic.json")
			if len(problems) > 0 {
				t.Fatal(strings.Join(problems, "\n"))
			}
			data, err := os.ReadFile(script)
			if err != nil {
				t.Fatal(err)
			}
			var out bytes.Buffer
			code, err := logic.RunScript(p, data, &out)
			if err != nil || code != 0 {
				t.Fatalf("exit %d, %v\n%s", code, err, out.String())
			}
		})
	}
}

// TestPiecesNeedTheirRulesIncluded: a source's own rules.json must
// include the pieces' rules, or they would never run.
func TestPiecesNeedTheirRulesIncluded(t *testing.T) {
	lib, _ := pieces.Default()
	dir := exampleSpace(t, lib, "button")
	if err := os.MkdirAll(filepath.Join(dir, "logic"), 0o755); err != nil {
		t.Fatal(err)
	}
	rules := filepath.Join(dir, "logic", "rules.json")
	if err := os.WriteFile(rules, []byte(`{"format": "webspace-rules/1"}`), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := Build(dir); err == nil || !strings.Contains(err.Error(), `must list "pieces.json" in include`) {
		t.Fatalf("got %v", err)
	}
	if err := os.WriteFile(rules, []byte(`{"format": "webspace-rules/1", "include": ["pieces.json"]}`), 0o644); err != nil {
		t.Fatal(err)
	}
	sp, err := Build(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := sp.Files[pieces.RulesFile]; ok {
		t.Fatal("the build would write over the source's own rules.json")
	}
}
