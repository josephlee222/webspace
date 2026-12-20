package main

import (
	"bytes"
	"compress/flate"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/store"
	"github.com/josephlee222/webspace/server/internal/voxfile"
)

func deflated(b []byte) []byte {
	var out bytes.Buffer
	w, _ := flate.NewWriter(&out, flate.BestSpeed)
	w.Write(b)
	w.Close()
	return out.Bytes()
}

// wsd data canvas lists, exports (as .vox with the space's palette) and
// clears saved builds.
func TestDataCanvasCommand(t *testing.T) {
	dir := t.TempDir()
	yard := filepath.Join(dir, "yard")
	if err := os.MkdirAll(yard, 0o755); err != nil {
		t.Fatal(err)
	}
	files := map[string]string{
		"space.json": `{"format":"webspace/1","title":"Yard","scene":{"url":"scene.glb"},"logic":"logic.json"}`,
		"logic.json": `{"format":"webspace-logic/1","canvases":{"bench":{"at":[0,0,0],"size":[2,3,4],"voxel":0.25,
		  "palette":["#ff0000","#00ff00"]}}}`,
	}
	for n, body := range files {
		if err := os.WriteFile(filepath.Join(yard, n), []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	cfg := filepath.Join(dir, "wsd.toml")
	if err := os.WriteFile(cfg, []byte("data_dir = \".\"\n[store]\npath = \"logic.db\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	size := [3]int{2, 3, 4}
	cells := make([]byte, 24)
	c := &logic.Canvas{Size: size}
	cells[c.Index(1, 2, 3)] = 2 // top, back right
	cells[c.Index(0, 0, 0)] = 1
	st, err := store.Open(filepath.Join(dir, "logic.db"), false)
	if err != nil {
		t.Fatal(err)
	}
	err = st.Batch([]store.Op{store.Put("c\x00/yard\x00bench", deflated(logic.PackCanvas(size, cells)))})
	st.Close()
	if err != nil {
		t.Fatal(err)
	}

	if out := wsdData(t, 0, "--config", cfg, "canvas", "list", "/yard"); !strings.Contains(out, "bench") ||
		!strings.Contains(out, "2x3x4") {
		t.Fatalf("list: %s", out)
	}
	vox := filepath.Join(dir, "bench.vox")
	wsdData(t, 0, "--config", cfg, "canvas", "export", "/yard", "bench", vox)
	raw, err := os.ReadFile(vox)
	if err != nil {
		t.Fatal(err)
	}
	w, err := voxfile.Read(raw)
	if err != nil {
		t.Fatal(err)
	}
	// Canvas (x, y up, z) is file (x, size_z-1-z, y): back of the canvas is file y 0.
	if w.Size != [3]int{2, 4, 3} || w.At(1, 0, 2) != 2 || w.At(0, 3, 0) != 1 || w.Count() != 2 {
		t.Fatalf("vox %v count %d", w.Size, w.Count())
	}
	if w.Palette[0] != [4]uint8{255, 0, 0, 255} || w.Palette[1] != [4]uint8{0, 255, 0, 255} {
		t.Errorf("palette %v %v", w.Palette[0], w.Palette[1])
	}
	wsdData(t, 2, "--config", cfg, "canvas", "clear", "/yard", "bench") // no --yes
	wsdData(t, 0, "--config", cfg, "canvas", "clear", "/yard", "bench", "--yes")
	if out := wsdData(t, 0, "--config", cfg, "canvas", "list", "/yard"); !strings.Contains(out, "no saved canvases") {
		t.Fatalf("list after clear: %s", out)
	}
	wsdData(t, 2, "--config", cfg, "canvas", "dance", "/yard")
}
