package voxbuild

import (
	"bytes"
	"encoding/binary"
	"flag"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

// The builder's expected output: testdata/<case> is a small source,
// testdata/<case>/expected what it builds, byte for byte. After a change
// that is meant to change the output, look at the difference, then rewrite
// them with
//
//	go test ./internal/voxbuild -update
//
// and commit both. CI builds them on x64 and arm64 (and Windows and macOS),
// so they also hold the machines to the same bytes.
var update = flag.Bool("update", false, "rewrite the expected results in testdata")

var goldenCases = []string{"neon", "open", "logic", "pieces", "traffic", "districts"}

func TestBuildsWhatIsExpected(t *testing.T) {
	for _, name := range goldenCases {
		t.Run(name, func(t *testing.T) {
			dir := filepath.Join("testdata", name)
			expected := filepath.Join(dir, "expected")
			sp, err := Build(dir)
			if err != nil {
				t.Fatal(err)
			}
			out := filepath.Join(t.TempDir(), name)
			if _, err := sp.CopySource(out, false); err != nil {
				t.Fatal(err)
			}
			res, err := sp.Write(out, false)
			if err != nil {
				t.Fatal(err)
			}
			if *update {
				updateExpected(t, expected, out, res.Wrote)
				return
			}
			wrote := map[string]bool{}
			for _, rel := range res.Wrote {
				wrote[rel] = true
				compareOutput(t, expected, out, rel)
			}
			for _, rel := range filesIn(expected) {
				if !wrote[rel] && !strings.Contains(rel, ".got.") {
					t.Errorf("%s is expected; the build did not write it", rel)
				}
			}
		})
	}
}

// updateExpected makes dir hold exactly the files the build wrote into out.
// A picture with the same pixels stays as it is.
func updateExpected(t *testing.T, dir, out string, wrote []string) {
	t.Helper()
	for _, rel := range filesIn(dir) {
		if !slices.Contains(wrote, rel) {
			if err := os.Remove(filepath.Join(dir, filepath.FromSlash(rel))); err != nil {
				t.Fatal(err)
			}
		}
	}
	for _, rel := range wrote {
		got, err := os.ReadFile(filepath.Join(out, filepath.FromSlash(rel)))
		if err != nil {
			t.Fatal(err)
		}
		p := filepath.Join(dir, filepath.FromSlash(rel))
		if old, err := os.ReadFile(p); err == nil && (bytes.Equal(old, got) || samePicture(old, got)) {
			continue
		}
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, got, 0o644); err != nil {
			t.Fatal(err)
		}
		t.Logf("rewrote %s", p)
	}
}

// filesIn lists a folder's files as slash paths inside it.
func filesIn(dir string) []string {
	var out []string
	_ = filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			rel, _ := filepath.Rel(dir, p)
			out = append(out, filepath.ToSlash(rel))
		}
		return nil
	})
	return out
}

// compareOutput compares one file the build wrote (in out) with the expected
// one (in dir): byte for byte, pictures pixel for pixel. A different file is
// left beside the expected one as NAME.got.EXT.
func compareOutput(t *testing.T, dir, out, rel string) {
	t.Helper()
	got, err := os.ReadFile(filepath.Join(out, filepath.FromSlash(rel)))
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, filepath.FromSlash(rel))
	want, err := os.ReadFile(path)
	if err != nil {
		t.Errorf("the build wrote %s; it is not expected (%v)", rel, err)
		return
	}
	var why string
	switch ext := filepath.Ext(rel); {
	case bytes.Equal(got, want):
		return
	case ext == ".png":
		if samePicture(got, want) {
			return
		}
		why = "other pixels"
	case ext == ".glb":
		why = firstDifference(got, want)
	default:
		why = firstLineDifference(got, want)
	}
	ext := filepath.Ext(path)
	keep := strings.TrimSuffix(path, ext) + ".got" + ext
	_ = os.WriteFile(keep, got, 0o644)
	t.Errorf("%s is not as expected (%d vs %d bytes): %s; the new one is in %s", rel, len(got), len(want), why, keep)
}

// firstLineDifference shows the first line where two texts part.
func firstLineDifference(a, b []byte) string {
	la, lb := strings.Split(string(a), "\n"), strings.Split(string(b), "\n")
	for i := range max(len(la), len(lb)) {
		var x, y string
		if i < len(la) {
			x = la[i]
		}
		if i < len(lb) {
			y = lb[i]
		}
		if x != y {
			return fmt.Sprintf("line %d:\n got:  %s\n want: %s", i+1, x, y)
		}
	}
	return "same lines"
}

// firstDifference says where two .glb files part: in the JSON (with the
// text around it) or in the binary chunk.
func firstDifference(a, b []byte) string {
	ja, jb := glbJSON(a), glbJSON(b)
	if !bytes.Equal(ja, jb) {
		i := 0
		for i < len(ja) && i < len(jb) && ja[i] == jb[i] {
			i++
		}
		lo := max(0, i-120)
		return fmt.Sprintf("JSON at byte %d:\n got:  %s\n want: %s", i, clip(ja, lo, i+80), clip(jb, lo, i+80))
	}
	i := 0
	for i < len(a) && i < len(b) && a[i] == b[i] {
		i++
	}
	return fmt.Sprintf("binary chunk at file byte %d", i)
}

func glbJSON(g []byte) []byte {
	if len(g) < 20 {
		return nil
	}
	n := int(binary.LittleEndian.Uint32(g[12:]))
	return g[20:min(len(g), 20+n)]
}

func clip(b []byte, lo, hi int) string {
	return string(b[min(lo, len(b)):min(hi, len(b))])
}
