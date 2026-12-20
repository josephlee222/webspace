package voxbuild

import (
	"encoding/binary"
	"math"

	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// glbWriter is gltfgen.GLB: one binary buffer, its views and accessors,
// written in the order the kit writes them.
type glbWriter struct {
	bin       []byte
	views     []any
	accessors []any
}

const (
	targetArray   = 34962
	targetElement = 34963
)

func (g *glbWriter) view(data []byte, target int) int {
	for len(g.bin)%4 != 0 {
		g.bin = append(g.bin, 0)
	}
	v := pyjson.NewObject("buffer", pyjson.Int(0), "byteOffset", pyjson.Int(len(g.bin)),
		"byteLength", pyjson.Int(len(data)))
	if target != 0 {
		v.Set("target", pyjson.Int(target))
	}
	g.bin = append(g.bin, data...)
	g.views = append(g.views, v)
	return len(g.views) - 1
}

// floats writes rows of n floats (flat) as a float accessor of kind
// ("VEC2", "VEC3"); minmax adds each column's smallest and largest.
func (g *glbWriter) floats(flat []float64, n int, kind string, minmax bool) int {
	data := make([]byte, 4*len(flat))
	for i, f := range flat {
		binary.LittleEndian.PutUint32(data[4*i:], math.Float32bits(float32(f)))
	}
	count := len(flat) / n
	a := pyjson.NewObject("bufferView", pyjson.Int(g.view(data, targetArray)), "componentType", pyjson.Int(5126),
		"count", pyjson.Int(count), "type", kind)
	if minmax {
		lo, hi := make([]any, n), make([]any, n)
		for k := range n {
			mn, mx := flat[k], flat[k]
			for r := 1; r < count; r++ {
				v := flat[r*n+k]
				mn, mx = min(mn, v), max(mx, v)
			}
			lo[k], hi[k] = pyjson.Float(mn), pyjson.Float(mx)
		}
		a.Set("min", lo)
		a.Set("max", hi)
	}
	g.accessors = append(g.accessors, a)
	return len(g.accessors) - 1
}

// numbers is floats for rows that keep Python's number kinds (collider
// hull points from voxspace.json may be whole numbers), with min and max.
func (g *glbWriter) numbers(rows [][]any, kind string) int {
	n := len(rows[0])
	data := make([]byte, 0, 4*n*len(rows))
	for _, row := range rows {
		for _, v := range row {
			data = binary.LittleEndian.AppendUint32(data, math.Float32bits(float32(num(v))))
		}
	}
	a := pyjson.NewObject("bufferView", pyjson.Int(g.view(data, targetArray)), "componentType", pyjson.Int(5126),
		"count", pyjson.Int(len(rows)), "type", kind)
	lo, hi := make([]any, n), make([]any, n)
	for k := range n {
		lo[k], hi[k] = rows[0][k], rows[0][k]
		for _, row := range rows[1:] {
			if num(row[k]) < num(lo[k]) {
				lo[k] = row[k]
			}
			if num(row[k]) > num(hi[k]) {
				hi[k] = row[k]
			}
		}
	}
	a.Set("min", lo)
	a.Set("max", hi)
	g.accessors = append(g.accessors, a)
	return len(g.accessors) - 1
}

func (g *glbWriter) indices(idx []uint32) int {
	big := false
	for _, i := range idx {
		if i > 65535 {
			big = true
			break
		}
	}
	var data []byte
	ctype := 5123
	if big {
		ctype = 5125
		data = make([]byte, 4*len(idx))
		for i, v := range idx {
			binary.LittleEndian.PutUint32(data[4*i:], v)
		}
	} else {
		data = make([]byte, 2*len(idx))
		for i, v := range idx {
			binary.LittleEndian.PutUint16(data[2*i:], uint16(v))
		}
	}
	g.accessors = append(g.accessors, pyjson.NewObject("bufferView", pyjson.Int(g.view(data, targetElement)),
		"componentType", pyjson.Int(ctype), "count", pyjson.Int(len(idx)), "type", "SCALAR"))
	return len(g.accessors) - 1
}

// packGLB is gltfgen.pack_glb: header, JSON chunk and BIN chunk, both
// padded to 4 bytes.
func packGLB(doc *pyjson.Object, bin []byte) []byte {
	js := pyjson.Compact(doc)
	for len(js)%4 != 0 {
		js = append(js, ' ')
	}
	pad := (4 - len(bin)%4) % 4
	total := 12 + 8 + len(js) + 8 + len(bin) + pad
	out := make([]byte, 0, total)
	out = binary.LittleEndian.AppendUint32(out, 0x46546C67)
	out = binary.LittleEndian.AppendUint32(out, 2)
	out = binary.LittleEndian.AppendUint32(out, uint32(total))
	out = binary.LittleEndian.AppendUint32(out, uint32(len(js)))
	out = binary.LittleEndian.AppendUint32(out, 0x4E4F534A)
	out = append(out, js...)
	out = binary.LittleEndian.AppendUint32(out, uint32(len(bin)+pad))
	out = binary.LittleEndian.AppendUint32(out, 0x004E4942)
	out = append(out, bin...)
	return append(out, make([]byte, pad)...)
}
