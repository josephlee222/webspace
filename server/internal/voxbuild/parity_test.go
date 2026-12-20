package voxbuild

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

// TestParity builds the sources listed in VOXBUILD_PARITY (folders, by the
// OS path list separator) and compares each scene.glb with the one the
// kit wrote there (`build.py parity` sets it up). A mismatch leaves wsd's
// file beside it as scene.wsd.glb.
func TestParity(t *testing.T) {
	dirs := os.Getenv("VOXBUILD_PARITY")
	if dirs == "" {
		t.Skip("VOXBUILD_PARITY is not set (python tools/build.py parity runs this)")
	}
	for _, dir := range filepath.SplitList(dirs) {
		t.Run(filepath.Base(dir), func(t *testing.T) {
			want, err := os.ReadFile(filepath.Join(dir, "scene.glb"))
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
				out := filepath.Join(dir, "scene.wsd.glb")
				_ = os.WriteFile(out, got, 0o644)
				t.Fatalf("scene.glb differs from the kit's (%d vs %d bytes): %s; wsd's is in %s", len(got), len(want),
					firstDifference(got, want), out)
			}
		})
	}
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
