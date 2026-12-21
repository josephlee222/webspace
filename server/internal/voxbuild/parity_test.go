package voxbuild

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// TestParity builds the sources listed in VOXBUILD_PARITY (folders, by the
// OS path list separator) into a temporary folder and compares every file
// wsd writes with the one the kit wrote in the source folder (`build.py
// parity` sets it up): scene.glb, space.json, logic.json, logic/nav.json,
// the set models and views.json byte for byte, blueprint pictures pixel for
// pixel. A mismatch leaves wsd's file beside the kit's as NAME.wsd.EXT.
func TestParity(t *testing.T) {
	dirs := os.Getenv("VOXBUILD_PARITY")
	if dirs == "" {
		t.Skip("VOXBUILD_PARITY is not set (python tools/build.py parity runs this)")
	}
	for _, dir := range filepath.SplitList(dirs) {
		t.Run(filepath.Base(dir), func(t *testing.T) {
			sp, err := Build(dir)
			if err != nil {
				t.Fatal(err)
			}
			out := filepath.Join(t.TempDir(), filepath.Base(dir))
			if _, err := sp.CopySource(out, false); err != nil {
				t.Fatal(err)
			}
			res, err := sp.Write(out, false)
			if err != nil {
				t.Fatal(err)
			}
			wrote := map[string]bool{}
			for _, rel := range res.Wrote {
				wrote[rel] = true
				compareOutput(t, dir, out, rel)
			}
			for _, sub := range []string{"sets", "blueprints/thumbs"} {
				_ = filepath.WalkDir(filepath.Join(dir, filepath.FromSlash(sub)), func(p string, d fs.DirEntry, err error) error {
					if err == nil && !d.IsDir() && !strings.Contains(d.Name(), ".wsd.") && !strings.HasSuffix(d.Name(), ".vox") {
						rel, _ := filepath.Rel(dir, p)
						if !wrote[filepath.ToSlash(rel)] {
							t.Errorf("the kit wrote %s; wsd did not", filepath.ToSlash(rel))
						}
					}
					return nil
				})
			}
			if !wrote["scene.glb"] || !wrote["space.json"] {
				t.Errorf("wsd wrote %v", res.Wrote)
			}
		})
	}
}

// compareOutput compares one file wsd wrote (in out) with the kit's (in dir).
func compareOutput(t *testing.T, dir, out, rel string) {
	t.Helper()
	got, err := os.ReadFile(filepath.Join(out, filepath.FromSlash(rel)))
	if err != nil {
		t.Fatal(err)
	}
	kitPath := filepath.Join(dir, filepath.FromSlash(rel))
	want, err := os.ReadFile(kitPath)
	if err != nil {
		t.Errorf("wsd wrote %s; the kit did not (%v)", rel, err)
		return
	}
	var why string
	switch ext := filepath.Ext(rel); {
	case strings.HasPrefix(rel, "blueprints/thumbs/"):
		if samePicture(got, want) {
			return
		}
		why = "other pixels"
	case bytes.Equal(got, want):
		return
	case ext == ".glb":
		why = firstDifference(got, want)
	default:
		why = firstLineDifference(got, want)
	}
	ext := filepath.Ext(kitPath)
	keep := strings.TrimSuffix(kitPath, ext) + ".wsd" + ext
	_ = os.WriteFile(keep, got, 0o644)
	t.Errorf("%s differs from the kit's (%d vs %d bytes): %s; wsd's is in %s", rel, len(got), len(want), why, keep)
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
			return fmt.Sprintf("line %d:\n wsd: %s\n kit: %s", i+1, x, y)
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
		return fmt.Sprintf("JSON at byte %d:\n wsd: %s\n kit: %s", i, clip(ja, lo, i+80), clip(jb, lo, i+80))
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
