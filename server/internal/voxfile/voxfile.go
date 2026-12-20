// Package voxfile reads and writes MagicaVoxel .vox files (versions 150 and
// 200) the way the voxel kit does (tools/gltfgen/voxspace.py,
// read_vox_world and write_vox_world): every model of a file placed in one
// world grid by the scene graph's translations, with the file's palette.
//
// The room reads blueprints and a build canvas's starting blocks with it
// (0.4.0 M20.9); `wsd data canvas export` writes builds with it, and wsd's
// voxel space builder (M22-A) reads layers with it.
package voxfile

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"strconv"
	"strings"
)

// Limits.
const (
	// MaxSide is the largest model side MagicaVoxel allows.
	MaxSide = 256
	// MaxCells bounds a whole world grid (a file can place many models).
	MaxCells = 1 << 26
	// Air is the colour index of an empty cell.
	Air = 0
	// identity is the packed rotation of the identity matrix (nTRN _r).
	identity = 4
)

// ErrNotVox: the bytes are not a .vox file.
var ErrNotVox = errors.New("voxfile: not a .vox file")

// World is a .vox file's cubes in one grid, in the file's own axes (x, y,
// z up): Cells[x + Size[0]*(y + Size[1]*z)] is a colour index (0 empty).
// Corner is the world cube of the grid's low corner; Palette[i-1] is the
// RGBA of colour i.
type World struct {
	Size    [3]int
	Corner  [3]int
	Cells   []uint8
	Palette [256][4]uint8
}

// At returns the colour of cell (x, y, z), 0 outside the grid.
func (w *World) At(x, y, z int) uint8 {
	if x < 0 || y < 0 || z < 0 || x >= w.Size[0] || y >= w.Size[1] || z >= w.Size[2] {
		return Air
	}
	return w.Cells[x+w.Size[0]*(y+w.Size[1]*z)]
}

// Count is how many cells are filled.
func (w *World) Count() int {
	n := 0
	for _, c := range w.Cells {
		if c != Air {
			n++
		}
	}
	return n
}

type chunk struct {
	id         string
	body       []byte
	kids, kEnd int
}

func chunks(data []byte, start, end int) ([]chunk, error) {
	var out []chunk
	for i := start; i < end; {
		if i+12 > end {
			return nil, errors.New("voxfile: chunk header past the end of the file")
		}
		id := string(data[i : i+4])
		nc := int(int32(binary.LittleEndian.Uint32(data[i+4:])))
		nk := int(int32(binary.LittleEndian.Uint32(data[i+8:])))
		body := i + 12
		if nc < 0 || nk < 0 || body+nc+nk > end || body+nc+nk < body {
			return nil, fmt.Errorf("voxfile: chunk %q runs past its parent", id)
		}
		out = append(out, chunk{id: id, body: data[body : body+nc], kids: body + nc, kEnd: body + nc + nk})
		i = body + nc + nk
	}
	return out, nil
}

type reader struct {
	b   []byte
	i   int
	err error
}

func (r *reader) int() int {
	if r.err != nil {
		return 0
	}
	if r.i+4 > len(r.b) {
		r.err = errors.New("voxfile: a scene-graph chunk ends too early")
		return 0
	}
	v := int(int32(binary.LittleEndian.Uint32(r.b[r.i:])))
	r.i += 4
	return v
}

func (r *reader) str() string {
	n := r.int()
	if r.err != nil {
		return ""
	}
	if n < 0 || r.i+n > len(r.b) {
		r.err = errors.New("voxfile: a scene-graph string runs past its chunk")
		return ""
	}
	s := string(r.b[r.i : r.i+n])
	r.i += n
	return s
}

func (r *reader) dict() map[string]string {
	n := r.int()
	if r.err == nil && (n < 0 || n > 4096) {
		r.err = errors.New("voxfile: a scene-graph dictionary is too big")
	}
	out := map[string]string{}
	for k := 0; k < n && r.err == nil; k++ {
		key := r.str()
		out[key] = r.str()
	}
	return out
}

type node struct {
	kind  byte // 't', 'g', 's'
	attrs map[string]string
	child int               // transform
	frame map[string]string // transform's first frame
	kids  []int             // group children, shape models
}

type model struct {
	size [3]int
	rows []byte // x, y, z, colour; empty cells left out
}

// Read parses a .vox file into one world grid. Models are placed by the
// scene graph (translations only: rotated or mirrored models are
// refused); a file without one may hold a single model, at the origin.
// Hidden nodes are skipped; where models overlap the later one wins.
func Read(data []byte) (*World, error) {
	if len(data) < 20 || string(data[:4]) != "VOX " {
		return nil, ErrNotVox
	}
	if v := binary.LittleEndian.Uint32(data[4:]); v != 150 && v != 200 {
		return nil, fmt.Errorf("voxfile: version %d is not 150 or 200", v)
	}
	top, err := chunks(data, 8, len(data))
	if err != nil {
		return nil, err
	}
	if len(top) == 0 || top[0].id != "MAIN" {
		return nil, errors.New("voxfile: no MAIN chunk")
	}
	kids, err := chunks(data, top[0].kids, top[0].kEnd)
	if err != nil {
		return nil, err
	}
	var models []model
	var sizes [][3]int
	nodes := map[int]*node{}
	var palette *[256][4]uint8
	for _, c := range kids {
		switch c.id {
		case "SIZE":
			if len(c.body) < 12 {
				return nil, errors.New("voxfile: SIZE chunk too short")
			}
			var s [3]int
			for k := range 3 {
				s[k] = int(int32(binary.LittleEndian.Uint32(c.body[4*k:])))
				if s[k] <= 0 || s[k] > MaxSide {
					return nil, fmt.Errorf("voxfile: model size %v is outside 1..%d", s, MaxSide)
				}
			}
			sizes = append(sizes, s)
		case "XYZI":
			if len(models) >= len(sizes) {
				return nil, errors.New("voxfile: XYZI without a SIZE before it")
			}
			if len(c.body) < 4 {
				return nil, errors.New("voxfile: XYZI chunk too short")
			}
			n := int(int32(binary.LittleEndian.Uint32(c.body)))
			if n < 0 || 4+4*n > len(c.body) || 4+4*n < 4 {
				return nil, errors.New("voxfile: XYZI count runs past the chunk")
			}
			s := sizes[len(models)]
			rows := make([]byte, 0, 4*n)
			for i := 0; i < n; i++ {
				r := c.body[4+4*i : 8+4*i]
				if int(r[0]) >= s[0] || int(r[1]) >= s[1] || int(r[2]) >= s[2] {
					return nil, errors.New("voxfile: a cube lies outside its model")
				}
				if r[3] != Air {
					rows = append(rows, r...)
				}
			}
			models = append(models, model{size: s, rows: rows})
		case "RGBA":
			if len(c.body) < 1024 {
				return nil, errors.New("voxfile: RGBA chunk too short")
			}
			palette = new([256][4]uint8)
			for i := range 256 {
				copy(palette[i][:], c.body[4*i:4*i+4])
			}
		case "nTRN", "nGRP", "nSHP":
			r := &reader{b: c.body}
			id := r.int()
			nd := &node{attrs: r.dict()}
			switch c.id {
			case "nTRN":
				nd.kind = 't'
				nd.child = r.int()
				r.int() // reserved
				r.int() // layer
				frames := max(0, min(r.int(), 1024))
				for f := 0; f < frames && r.err == nil; f++ {
					d := r.dict()
					if f == 0 {
						nd.frame = d
					}
				}
			case "nGRP":
				nd.kind = 'g'
				n := max(0, min(r.int(), 65536))
				for k := 0; k < n && r.err == nil; k++ {
					nd.kids = append(nd.kids, r.int())
				}
			default:
				nd.kind = 's'
				n := max(0, min(r.int(), 1024))
				for k := 0; k < n && r.err == nil; k++ {
					nd.kids = append(nd.kids, r.int())
					r.dict()
				}
			}
			if r.err != nil {
				return nil, r.err
			}
			nodes[id] = nd
		}
	}
	if len(models) == 0 {
		return nil, errors.New("voxfile: no models in the file")
	}
	if palette == nil {
		return nil, errors.New("voxfile: the file has no palette (RGBA chunk); save it from Goxel or MagicaVoxel with its palette")
	}
	type place struct {
		m  int
		at [3]int
	}
	var placed []place
	if len(nodes) == 0 {
		if len(models) != 1 {
			return nil, errors.New("voxfile: several models but no scene graph to place them")
		}
		placed = append(placed, place{0, [3]int{}})
	} else {
		var walk func(id int, t [3]int, depth int) error
		walk = func(id int, t [3]int, depth int) error {
			nd := nodes[id]
			if depth > 64 || nd == nil {
				return fmt.Errorf("voxfile: the scene graph points at a missing node %d", id)
			}
			if nd.attrs["_hidden"] == "1" {
				return nil
			}
			switch nd.kind {
			case 't':
				if r, ok := nd.frame["_r"]; ok {
					if v, err := strconv.Atoi(r); err != nil || v != identity {
						return errors.New("voxfile: a model is rotated or mirrored; apply the rotation to the model in the editor")
					}
				}
				d := [3]int{}
				if tr, ok := nd.frame["_t"]; ok {
					parts := strings.Fields(tr)
					if len(parts) != 3 {
						return errors.New("voxfile: a model translation is not three whole numbers")
					}
					for k, p := range parts {
						v, err := strconv.Atoi(p)
						if err != nil {
							return errors.New("voxfile: a model translation is not three whole numbers")
						}
						d[k] = v
					}
				}
				return walk(nd.child, [3]int{t[0] + d[0], t[1] + d[1], t[2] + d[2]}, depth+1)
			case 'g':
				for _, k := range nd.kids {
					if err := walk(k, t, depth+1); err != nil {
						return err
					}
				}
			default:
				for _, m := range nd.kids {
					if m < 0 || m >= len(models) {
						return fmt.Errorf("voxfile: a shape uses model %d, which the file does not have", m)
					}
					s := models[m].size
					placed = append(placed, place{m, [3]int{t[0] - s[0]/2, t[1] - s[1]/2, t[2] - s[2]/2}})
				}
			}
			return nil
		}
		if err := walk(0, [3]int{}, 0); err != nil {
			return nil, err
		}
	}
	w := &World{Palette: *palette}
	kept := placed[:0]
	for _, p := range placed {
		if len(models[p.m].rows) > 0 {
			kept = append(kept, p)
		}
	}
	if len(kept) == 0 {
		return w, nil
	}
	lo, hi := kept[0].at, kept[0].at
	for _, p := range kept {
		for k := range 3 {
			lo[k] = min(lo[k], p.at[k])
			hi[k] = max(hi[k], p.at[k]+models[p.m].size[k])
		}
	}
	size := [3]int{hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]}
	if size[0]*size[1]*size[2] > MaxCells {
		return nil, fmt.Errorf("voxfile: the models span %v cubes, more than %d in all", size, MaxCells)
	}
	w.Size, w.Corner = size, lo
	w.Cells = make([]uint8, size[0]*size[1]*size[2])
	for _, p := range kept {
		rows := models[p.m].rows
		for i := 0; i < len(rows); i += 4 {
			x, y, z := int(rows[i])+p.at[0]-lo[0], int(rows[i+1])+p.at[1]-lo[1], int(rows[i+2])+p.at[2]-lo[2]
			w.Cells[x+size[0]*(y+size[1]*z)] = rows[i+3]
		}
	}
	return w, nil
}

func putInt(b *bytes.Buffer, v int) {
	var tmp [4]byte
	binary.LittleEndian.PutUint32(tmp[:], uint32(int32(v)))
	b.Write(tmp[:])
}

func putString(b *bytes.Buffer, s string) {
	putInt(b, len(s))
	b.WriteString(s)
}

func putDict(b *bytes.Buffer, kv ...string) {
	putInt(b, len(kv)/2)
	for _, s := range kv {
		putString(b, s)
	}
}

func putChunk(out *bytes.Buffer, id string, body, kids []byte) {
	out.WriteString(id)
	putInt(out, len(body))
	putInt(out, len(kids))
	out.Write(body)
	out.Write(kids)
}

// Write encodes w as a .vox file (version 150 with a scene graph), byte for
// byte as the voxel kit's write_vox_world: cut into models of at most
// MaxSide a side, each trimmed to its cubes and placed by a translation;
// empty tiles are left out.
func Write(w *World) []byte {
	type part struct {
		size  [3]int
		place [3]int
		rows  []byte
	}
	var parts []part
	sx, sy, sz := w.Size[0], w.Size[1], w.Size[2]
	for x0 := 0; x0 < sx; x0 += MaxSide {
		for y0 := 0; y0 < sy; y0 += MaxSide {
			for z0 := 0; z0 < sz; z0 += MaxSide {
				x1, y1, z1 := min(x0+MaxSide, sx), min(y0+MaxSide, sy), min(z0+MaxSide, sz)
				lo := [3]int{x1, y1, z1}
				hi := [3]int{x0, y0, z0}
				for z := z0; z < z1; z++ {
					for y := y0; y < y1; y++ {
						for x := x0; x < x1; x++ {
							if w.Cells[x+sx*(y+sy*z)] != Air {
								lo = [3]int{min(lo[0], x), min(lo[1], y), min(lo[2], z)}
								hi = [3]int{max(hi[0], x+1), max(hi[1], y+1), max(hi[2], z+1)}
							}
						}
					}
				}
				if lo[0] >= hi[0] {
					continue
				}
				size := [3]int{hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]}
				p := part{size: size}
				for k := range 3 {
					// MagicaVoxel places a model by its centre, size / 2.
					p.place[k] = w.Corner[k] + lo[k] + size[k]/2
				}
				// XYZI order: z, then y, then x (as MagicaVoxel writes them).
				for z := lo[2]; z < hi[2]; z++ {
					for y := lo[1]; y < hi[1]; y++ {
						for x := lo[0]; x < hi[0]; x++ {
							if c := w.Cells[x+sx*(y+sy*z)]; c != Air {
								p.rows = append(p.rows, byte(x-lo[0]), byte(y-lo[1]), byte(z-lo[2]), c)
							}
						}
					}
				}
				parts = append(parts, p)
			}
		}
	}
	var kids bytes.Buffer
	for _, p := range parts {
		var s bytes.Buffer
		putInt(&s, p.size[0])
		putInt(&s, p.size[1])
		putInt(&s, p.size[2])
		putChunk(&kids, "SIZE", s.Bytes(), nil)
		var xyzi bytes.Buffer
		putInt(&xyzi, len(p.rows)/4)
		xyzi.Write(p.rows)
		putChunk(&kids, "XYZI", xyzi.Bytes(), nil)
	}
	// Scene graph: root transform 0 -> group 1 -> (transform, shape) per model.
	var b bytes.Buffer
	putInt(&b, 0)
	putDict(&b)
	putInt(&b, 1)
	putInt(&b, -1)
	putInt(&b, -1)
	putInt(&b, 1)
	putDict(&b)
	putChunk(&kids, "nTRN", b.Bytes(), nil)
	b.Reset()
	putInt(&b, 1)
	putDict(&b)
	putInt(&b, len(parts))
	for i := range parts {
		putInt(&b, 2+2*i)
	}
	putChunk(&kids, "nGRP", b.Bytes(), nil)
	for i, p := range parts {
		id := 2 + 2*i
		b.Reset()
		putInt(&b, id)
		putDict(&b)
		putInt(&b, id+1)
		putInt(&b, -1)
		putInt(&b, 0)
		putInt(&b, 1)
		putDict(&b, "_t", fmt.Sprintf("%d %d %d", p.place[0], p.place[1], p.place[2]))
		putChunk(&kids, "nTRN", b.Bytes(), nil)
		b.Reset()
		putInt(&b, id+1)
		putDict(&b)
		putInt(&b, 1)
		putInt(&b, i)
		putDict(&b)
		putChunk(&kids, "nSHP", b.Bytes(), nil)
	}
	var pal [1024]byte
	for i := range 256 {
		copy(pal[4*i:], w.Palette[i][:])
	}
	putChunk(&kids, "RGBA", pal[:], nil)
	var out bytes.Buffer
	out.WriteString("VOX ")
	putInt(&out, 150)
	putChunk(&out, "MAIN", nil, kids.Bytes())
	return out.Bytes()
}
