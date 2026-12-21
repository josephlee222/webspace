package voxfile

import (
	"bytes"
	"encoding/binary"
	"os"
	"strings"
	"testing"
)

// testdata/kit.vox was written by the voxel kit (voxspace.write_vox_world):
// a 20 x 5 x 7 grid at corner (-3, 2, 0) with 28 cubes. The kit writes the
// sample generators' sources and wsd the pieces' models, so both write a
// world the same way.
func TestReadsWhatTheKitWrites(t *testing.T) {
	data, err := os.ReadFile("testdata/kit.vox")
	if err != nil {
		t.Fatal(err)
	}
	w, err := Read(data)
	if err != nil {
		t.Fatal(err)
	}
	if w.Size != [3]int{20, 5, 7} || w.Corner != [3]int{-3, 2, 0} || w.Count() != 28 {
		t.Fatalf("size %v corner %v count %d", w.Size, w.Corner, w.Count())
	}
	if w.At(3, 2, 4) != 7 || w.At(19, 4, 6) != 255 || w.At(6, 2, 2) != 12 || w.At(0, 1, 0) != 0 {
		t.Fatal("cells are not where the kit put them")
	}
	if w.Palette[6] != [4]uint8{7, 21, 49, 255} {
		t.Fatalf("palette entry 6 = %v", w.Palette[6])
	}
	// Writing it again gives the kit's bytes: same models, places and order.
	if got := Write(w); !bytes.Equal(got, data) {
		t.Fatalf("Write differs from the kit (%d bytes, want %d)", len(got), len(data))
	}
}

func TestRoundTripAcrossModels(t *testing.T) {
	w := &World{Size: [3]int{300, 2, 3}, Corner: [3]int{5, -1, 0}}
	w.Cells = make([]uint8, 300*2*3)
	w.Cells[0] = 3
	w.Cells[299+300*(1+2*2)] = 9 // in the second tile (x 256 and up)
	w.Palette[2] = [4]uint8{1, 2, 3, 255}
	back, err := Read(Write(w))
	if err != nil {
		t.Fatal(err)
	}
	if back.Size != w.Size || back.Corner != w.Corner || !bytes.Equal(back.Cells, w.Cells) || back.Palette != w.Palette {
		t.Fatalf("round trip: size %v corner %v", back.Size, back.Corner)
	}
}

func TestEmptyWorld(t *testing.T) {
	w := &World{Size: [3]int{4, 4, 4}, Cells: make([]uint8, 64)}
	back, err := Read(Write(w))
	if err == nil || back != nil {
		t.Fatal("a file with no models should be refused, as the kit refuses it")
	}
}

func TestRefusesBrokenFiles(t *testing.T) {
	good, _ := os.ReadFile("testdata/kit.vox")
	cases := map[string][]byte{
		"short":   []byte("VOX "),
		"magic":   append([]byte("XOV "), good[4:]...),
		"version": append(append([]byte("VOX "), 99, 0, 0, 0), good[8:]...),
		"cut":     good[:len(good)-200],
	}
	for name, data := range cases {
		if _, err := Read(data); err == nil {
			t.Errorf("%s: no error", name)
		}
	}
}

// FuzzRead: no input panics or allocates without bound.
func FuzzRead(f *testing.F) {
	good, _ := os.ReadFile("testdata/kit.vox")
	f.Add(good)
	f.Add([]byte("VOX \x96\x00\x00\x00MAIN\x00\x00\x00\x00\x00\x00\x00\x00"))
	f.Fuzz(func(t *testing.T, data []byte) {
		w, err := Read(data)
		if err != nil {
			return
		}
		if len(w.Cells) != w.Size[0]*w.Size[1]*w.Size[2] {
			t.Fatal("cells do not match the size")
		}
	})
}

func TestSingleModelWithoutSceneGraph(t *testing.T) {
	var kids bytes.Buffer
	var s bytes.Buffer
	for _, v := range []int{2, 2, 2} {
		putInt(&s, v)
	}
	putChunk(&kids, "SIZE", s.Bytes(), nil)
	var x bytes.Buffer
	putInt(&x, 1)
	x.Write([]byte{1, 0, 1, 5})
	putChunk(&kids, "XYZI", x.Bytes(), nil)
	putChunk(&kids, "RGBA", make([]byte, 1024), nil)
	var out bytes.Buffer
	out.WriteString("VOX ")
	_ = binary.Write(&out, binary.LittleEndian, int32(200))
	putChunk(&out, "MAIN", nil, kids.Bytes())
	w, err := Read(out.Bytes())
	if err != nil {
		t.Fatal(err)
	}
	// The grid spans the whole model, as in the kit.
	if w.Size != [3]int{2, 2, 2} || w.Corner != [3]int{} || w.At(1, 0, 1) != 5 || w.Count() != 1 {
		t.Fatalf("size %v corner %v cells %v", w.Size, w.Corner, w.Cells)
	}
}

// graphChunk makes a scene graph chunk from 32-bit numbers and strings.
func graphChunk(id string, parts ...any) []byte {
	var body, out bytes.Buffer
	for _, p := range parts {
		switch v := p.(type) {
		case int:
			putInt(&body, v)
		case string:
			putInt(&body, len(v))
			body.WriteString(v)
		}
	}
	putChunk(&out, id, body.Bytes(), nil)
	return out.Bytes()
}

// twoModels is two 2 x 2 x 2 models placed by the scene graph; MagicaVoxel
// places each by its centre (size / 2). rotation is the second one's "_r".
func twoModels(rotation string) []byte {
	var kids bytes.Buffer
	for colour := range 2 {
		var size, cubes bytes.Buffer
		for range 3 {
			putInt(&size, 2)
		}
		putChunk(&kids, "SIZE", size.Bytes(), nil)
		putInt(&cubes, 8)
		for i := range byte(8) {
			cubes.Write([]byte{i >> 2, i >> 1 & 1, i & 1, byte(colour + 1)})
		}
		putChunk(&kids, "XYZI", cubes.Bytes(), nil)
	}
	kids.Write(graphChunk("nTRN", 0, 0, 1, -1, 0, 1, 0))
	kids.Write(graphChunk("nGRP", 1, 0, 2, 2, 4))
	kids.Write(graphChunk("nTRN", 2, 0, 3, -1, 0, 1, 1, "_t", "1 1 1"))
	kids.Write(graphChunk("nSHP", 3, 0, 1, 0, 0))
	if rotation == "" {
		kids.Write(graphChunk("nTRN", 4, 0, 5, -1, 0, 1, 1, "_t", "11 1 1"))
	} else {
		kids.Write(graphChunk("nTRN", 4, 0, 5, -1, 0, 1, 2, "_t", "11 1 1", "_r", rotation))
	}
	kids.Write(graphChunk("nSHP", 5, 0, 1, 1, 0))
	putChunk(&kids, "RGBA", make([]byte, 1024), nil)
	var out bytes.Buffer
	out.WriteString("VOX ")
	_ = binary.Write(&out, binary.LittleEndian, int32(150))
	putChunk(&out, "MAIN", nil, kids.Bytes())
	return out.Bytes()
}

func TestSceneGraphPlacesModels(t *testing.T) {
	w, err := Read(twoModels(""))
	if err != nil {
		t.Fatal(err)
	}
	if w.Size != [3]int{12, 2, 2} || w.Corner != [3]int{} || w.Count() != 16 {
		t.Fatalf("size %v corner %v count %d", w.Size, w.Corner, w.Count())
	}
	if w.At(1, 1, 1) != 1 || w.At(2, 0, 0) != 0 || w.At(9, 0, 0) != 0 || w.At(10, 0, 0) != 2 {
		t.Error("the models are not where the scene graph puts them")
	}
}

func TestRotatedModelsAreRefused(t *testing.T) {
	if _, err := Read(twoModels("17")); err == nil || !strings.Contains(err.Error(), "rotated") {
		t.Errorf("err = %v", err)
	}
}
