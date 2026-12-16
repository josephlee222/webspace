package gltfstat

import (
	"bytes"
	"encoding/binary"
	"strconv"
	"strings"
	"testing"
)

// build assembles a GLB from a JSON document and an optional BIN chunk.
func build(js string, bin []byte) []byte {
	j := []byte(js)
	for len(j)%4 != 0 {
		j = append(j, ' ')
	}
	for len(bin)%4 != 0 {
		bin = append(bin, 0)
	}
	var b bytes.Buffer
	total := 12 + 8 + len(j)
	if bin != nil {
		total += 8 + len(bin)
	}
	b.WriteString("glTF")
	_ = binary.Write(&b, binary.LittleEndian, uint32(2))
	_ = binary.Write(&b, binary.LittleEndian, uint32(total))
	_ = binary.Write(&b, binary.LittleEndian, uint32(len(j)))
	_ = binary.Write(&b, binary.LittleEndian, uint32(chunkJSON))
	b.Write(j)
	if bin != nil {
		_ = binary.Write(&b, binary.LittleEndian, uint32(len(bin)))
		_ = binary.Write(&b, binary.LittleEndian, uint32(chunkBIN))
		b.Write(bin)
	}
	return b.Bytes()
}

func pngHeader(w, h uint32) []byte {
	b := []byte("\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR")
	b = binary.BigEndian.AppendUint32(b, w)
	b = binary.BigEndian.AppendUint32(b, h)
	return append(b, 8, 6, 0, 0, 0)
}

func ktx2Header(w, h uint32) []byte {
	b := []byte{0xAB, 'K', 'T', 'X', ' ', '2', '0', 0xBB, '\r', '\n', 0x1A, '\n'}
	b = binary.LittleEndian.AppendUint32(b, 0) // vkFormat
	b = binary.LittleEndian.AppendUint32(b, 1) // typeSize
	b = binary.LittleEndian.AppendUint32(b, w)
	return binary.LittleEndian.AppendUint32(b, h)
}

func jpegHeader(w, h uint16) []byte {
	b := []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x04, 0, 0} // SOI + tiny APP0
	b = append(b, 0xFF, 0xC0, 0x00, 0x11, 8)
	b = binary.BigEndian.AppendUint16(b, h)
	b = binary.BigEndian.AppendUint16(b, w)
	return append(b, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0)
}

func read(t *testing.T, glb []byte) *Stats {
	t.Helper()
	s, err := Read(bytes.NewReader(glb), int64(len(glb)))
	if err != nil {
		t.Fatalf("Read: %v", err)
	}
	return s
}

func TestCountsTrianglesAndDrawCallsPerInstance(t *testing.T) {
	// mesh 0: one indexed primitive with 300 indices (100 tris) and one
	// non-indexed with 30 positions (10 tris); used by two nodes. Mesh 1 is
	// a strip of 12 vertices (10 tris) used once. Node 3 is not in the scene.
	js := `{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0,2]}],
	"nodes":[{"mesh":0,"children":[1]},{"mesh":0},{"mesh":1},{"mesh":1}],
	"meshes":[{"primitives":[{"attributes":{"POSITION":1},"indices":0},{"attributes":{"POSITION":2}}]},
	          {"primitives":[{"attributes":{"POSITION":3},"mode":5}]}],
	"accessors":[{"count":300},{"count":100},{"count":30},{"count":12}]}`
	s := read(t, build(js, nil))
	if s.Triangles != 2*(100+10)+10 {
		t.Errorf("triangles = %d, want 230", s.Triangles)
	}
	if s.DrawCalls != 2*2+1 {
		t.Errorf("draw calls = %d, want 5", s.DrawCalls)
	}
	if s.Nodes != 4 {
		t.Errorf("nodes = %d", s.Nodes)
	}
}

func TestCycleInNodeTreeTerminates(t *testing.T) {
	js := `{"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"children":[1]},{"children":[0]}],
	"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],"accessors":[{"count":3}]}`
	if s := read(t, build(js, nil)); s.Triangles != 1 {
		t.Errorf("triangles = %d, want 1", s.Triangles)
	}
}

func TestTextureMemoryFromEmbeddedHeaders(t *testing.T) {
	var bin []byte
	png := pngHeader(1024, 512)
	ktx := ktx2Header(2048, 2048)
	jpg := jpegHeader(256, 256)
	bin = append(bin, png...)
	for len(bin)%4 != 0 {
		bin = append(bin, 0)
	}
	ktxOff := len(bin)
	bin = append(bin, ktx...)
	jpgOff := len(bin)
	bin = append(bin, jpg...)
	js := `{"buffers":[{"byteLength":` + itoa(len(bin)) + `}],
	"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":` + itoa(len(png)) + `},
	               {"buffer":0,"byteOffset":` + itoa(ktxOff) + `,"byteLength":` + itoa(len(ktx)) + `},
	               {"buffer":0,"byteOffset":` + itoa(jpgOff) + `,"byteLength":` + itoa(len(jpg)) + `}],
	"images":[{"bufferView":0,"mimeType":"image/png"},{"bufferView":1,"mimeType":"image/ktx2"},
	          {"bufferView":2,"mimeType":"image/jpeg"},{"uri":"far.png"}]}`
	s := read(t, build(js, bin))
	want := int64(1024*512*4*4/3) + int64(2048*2048*1*4/3) + int64(256*256*4*4/3)
	if s.TextureBytes != want {
		t.Errorf("texture bytes = %d, want %d", s.TextureBytes, want)
	}
	if s.Images != 4 || len(s.Notes) != 1 || !strings.Contains(s.Notes[0], "external") {
		t.Errorf("images %d notes %q", s.Images, s.Notes)
	}
}

func TestUnsupportedRequiredExtension(t *testing.T) {
	js := `{"extensionsUsed":["KHR_draco_mesh_compression","KHR_texture_basisu"],
	"extensionsRequired":["KHR_draco_mesh_compression","KHR_texture_basisu"]}`
	s := read(t, build(js, nil))
	if len(s.Unsupported) != 1 || s.Unsupported[0] != "KHR_draco_mesh_compression" {
		t.Errorf("unsupported = %q", s.Unsupported)
	}
}

func TestRejectsBadInput(t *testing.T) {
	cases := map[string][]byte{
		"short":     []byte("glTF"),
		"magic":     append([]byte("nope"), make([]byte, 20)...),
		"truncated": build(`{"a":1}`, nil)[:22],
		"json":      build(`{not json`, nil),
	}
	for name, b := range cases {
		if _, err := Read(bytes.NewReader(b), int64(len(b))); err == nil {
			t.Errorf("%s: no error", name)
		}
	}
	// A bufferView past the BIN chunk is a note, not a crash.
	js := `{"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":9999}],"images":[{"bufferView":0}]}`
	s := read(t, build(js, []byte{1, 2, 3, 4}))
	if len(s.Notes) != 1 {
		t.Errorf("notes %q", s.Notes)
	}
}

func FuzzRead(f *testing.F) {
	f.Add(build(`{"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],"accessors":[{"count":3}]}`, nil))
	f.Add(build(`{"bufferViews":[{"byteLength":24}],"images":[{"bufferView":0}]}`, pngHeader(4, 4)))
	f.Fuzz(func(t *testing.T, b []byte) {
		_, _ = Read(bytes.NewReader(b), int64(len(b)))
	})
}

func itoa(n int) string { return strconv.Itoa(n) }
