package pieces

import (
	"crypto/sha256"
	"encoding/hex"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// kitLibrary is the kit's own library, which library/ copies.
const kitLibrary = "../../../tools/gltfgen/piece_library"

func golden(e *Expansion) *pyjson.Object {
	one := func(data []byte) any {
		if v, err := pyjson.Parse(data); err == nil {
			return pyjson.NewObject("json", v)
		}
		sum := sha256.Sum256(data)
		return pyjson.NewObject("sha256", hex.EncodeToString(sum[:]), "bytes", pyjson.Int(len(data)))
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
		models.Set(k, one(e.Models[k]))
	}
	return pyjson.NewObject("doc", e.Doc, "files", files, "models", models)
}

func sortStrings(s []string) []string {
	sort.Strings(s)
	return s
}

// TestGoldens expands every template's example and compares with what the
// kit's pieces.py wrote (python tools/build.py pieces).
func TestGoldens(t *testing.T) {
	lib, err := Default()
	if err != nil {
		t.Fatal(err)
	}
	if len(lib.Templates) < 19 {
		t.Fatalf("%d templates", len(lib.Templates))
	}
	for _, kind := range lib.Kinds() {
		t.Run(kind, func(t *testing.T) {
			want, err := os.ReadFile(filepath.Join(kitLibrary, "goldens", kind+".json"))
			if err != nil {
				t.Fatal(err)
			}
			exp, err := lib.Expand(lib.ExampleDoc(kind), nil)
			if err != nil {
				t.Fatal(err)
			}
			got := append(pyjson.Indent(golden(exp), 2), '\n')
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
}

// TestLibraryCopyIsCurrent: library/ is the kit's piece_library.
func TestLibraryCopyIsCurrent(t *testing.T) {
	for _, pattern := range []string{"*.json", "sounds/*.wav"} {
		kit, _ := filepath.Glob(filepath.Join(kitLibrary, pattern))
		mine, _ := filepath.Glob(filepath.Join("library", pattern))
		if len(kit) != len(mine) {
			t.Fatalf("%s: %d files in the kit, %d here (python tools/build.py pieces)", pattern, len(kit), len(mine))
		}
		for _, k := range kit {
			a, _ := os.ReadFile(k)
			rel, _ := filepath.Rel(kitLibrary, k)
			b, err := os.ReadFile(filepath.Join("library", rel))
			if err != nil || string(a) != string(b) {
				t.Fatalf("%s differs from the kit's (python tools/build.py pieces)", k)
			}
		}
	}
}
