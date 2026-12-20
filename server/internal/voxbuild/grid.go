package voxbuild

import (
	"fmt"
	"math"

	"github.com/josephlee222/webspace/server/internal/pyjson"
	"github.com/josephlee222/webspace/server/internal/voxfile"
)

// Air is the colour index of an empty cube.
const Air = 0

// MaxColours is the most colours a palette holds (index 0 is air).
const MaxColours = 255

// Materials a palette colour can use (voxel.MATERIALS).
var Materials = []string{"voxel", "water", "glow"}

// Palette is voxel.Palette: colours by index (0 is air), each with its
// material and its extras (water flow, glow light, neon).
type Palette struct {
	Hex      []string // "#rrggbb", lower case; [0] is ""
	Material []string // [0] is ""
	Flow     map[int][2]float64
	Light    map[int]*pyjson.Object // glow colours that give light: their settings
	Neon     map[int]*Neon
}

// NewPalette makes a palette holding only air.
func NewPalette() *Palette {
	return &Palette{Hex: []string{""}, Material: []string{""}, Flow: map[int][2]float64{},
		Light: map[int]*pyjson.Object{}, Neon: map[int]*Neon{}}
}

// colourExtras are a palette colour's optional settings (Palette.add's
// flow, light and neon).
type colourExtras struct {
	flow  *[2]float64
	light *pyjson.Object
	neon  *Neon
}

// Add is Palette.add.
func (p *Palette) Add(hex, material string, ex colourExtras) (int, error) {
	if len(p.Hex) > MaxColours {
		return 0, fmt.Errorf("a palette holds at most %d colours", MaxColours)
	}
	if _, err := SRGBToLinear(hex); err != nil {
		return 0, err
	}
	i := len(p.Hex)
	p.Hex = append(p.Hex, lower(hex))
	p.Material = append(p.Material, material)
	if ex.flow != nil {
		p.Flow[i] = *ex.flow
	}
	if ex.light != nil {
		p.Light[i] = ex.light
	}
	if ex.neon != nil {
		p.Neon[i] = ex.neon
	}
	return i, nil
}

// Len is the number of entries, air included.
func (p *Palette) Len() int { return len(p.Hex) }

// Kind is the mesh material a colour's cubes go in: its material, or
// "neon" / "holo" for a neon colour.
func (p *Palette) Kind(i int) string {
	if n, ok := p.Neon[i]; ok {
		if n.Holo {
			return "holo"
		}
		return "neon"
	}
	return p.Material[i]
}

// Linear is the colour in linear RGB.
func (p *Palette) Linear(i int) [3]float64 {
	c, _ := SRGBToLinear(p.Hex[i])
	return c
}

func lower(s string) string {
	b := []byte(s)
	for i, c := range b {
		if c >= 'A' && c <= 'Z' {
			b[i] = c + 32
		}
	}
	return string(b)
}

// SRGBToLinear turns "#rrggbb" into linear RGB (voxel.srgb_to_linear).
func SRGBToLinear(hex string) ([3]float64, error) {
	s := hex
	for len(s) > 0 && s[0] == '#' {
		s = s[1:]
	}
	var out [3]float64
	if len(s) != 6 {
		return out, fmt.Errorf("colour %s is not #rrggbb", pyjson.ReprString(hex))
	}
	for k := range 3 {
		var n int
		if _, err := fmt.Sscanf(s[2*k:2*k+2], "%02x", &n); err != nil || !isHex(s[2*k:2*k+2]) {
			return out, fmt.Errorf("invalid literal for int() with base 16: %s", pyjson.ReprString(s[2*k:2*k+2]))
		}
		out[k] = srgbTable[n]
	}
	return out, nil
}

func isHex(s string) bool {
	for _, c := range s {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f' || c >= 'A' && c <= 'F') {
			return false
		}
	}
	return true
}

// Grid is voxel.VoxelGrid: a box of cubes from Lo (metres), Voxel metres
// each. V holds palette indexes in C order: V[(x*Shape[1]+y)*Shape[2]+z].
type Grid struct {
	Lo    [3]float64
	Voxel float64
	Shape [3]int
	Pal   *Palette
	V     []uint8
}

// NewGrid is VoxelGrid(lo, hi, voxel, palette).
func NewGrid(lo, hi [3]float64, voxel float64, pal *Palette) (*Grid, error) {
	if voxel <= 0 {
		return nil, fmt.Errorf("voxel size must be positive")
	}
	g := &Grid{Lo: lo, Voxel: voxel, Pal: pal}
	for k := range 3 {
		g.Shape[k] = pyjson.RoundHalfEven((hi[k] - lo[k]) / voxel)
		if g.Shape[k] <= 0 {
			return nil, fmt.Errorf("grid has no cubes")
		}
	}
	n := g.Shape[0] * g.Shape[1] * g.Shape[2]
	if n > voxfile.MaxCells {
		return nil, fmt.Errorf("grid of %d x %d x %d cubes is too big", g.Shape[0], g.Shape[1], g.Shape[2])
	}
	g.V = make([]uint8, n)
	return g, nil
}

// Index is the flat index of cube (x, y, z).
func (g *Grid) Index(x, y, z int) int { return (x*g.Shape[1]+y)*g.Shape[2] + z }

// At is the cube at (x, y, z), Air outside the grid.
func (g *Grid) At(x, y, z int) uint8 {
	if x < 0 || y < 0 || z < 0 || x >= g.Shape[0] || y >= g.Shape[1] || z >= g.Shape[2] {
		return Air
	}
	return g.V[g.Index(x, y, z)]
}

// gridOffsets is voxspace._grid_offsets: whole cubes from the origin to
// the grid's low corner.
func gridOffsets(lo, origin [3]float64, voxel float64) ([3]int, error) {
	var off [3]int
	for k := range 3 {
		steps := (lo[k] - origin[k]) / voxel
		if math.Abs(steps-math.RoundToEven(steps)) > 1e-6 {
			return off, &Error{fmt.Sprintf("bounds.lo %s is not a whole number of %s m cubes from the origin %s",
				floatList(lo[:]), pyjson.Repr(voxel), floatList(origin[:]))}
		}
		off[k] = pyjson.RoundHalfEven(steps)
	}
	return off, nil
}

// floatList is Python's repr of a list of floats.
func floatList(v []float64) string {
	s := "["
	for i, f := range v {
		if i > 0 {
			s += ", "
		}
		s += pyjson.Repr(f)
	}
	return s + "]"
}

// voxToGrid is voxspace.vox_to_grid: a layer, prop or set model from its
// .vox file and its voxspace.json entry.
func voxToGrid(data []byte, voxel float64, lo [3]float64, hiRaw []any, origin [3]float64, materials *pyjson.Object,
	where string) (*Grid, error) {
	w, err := voxfile.Read(data)
	if err != nil {
		return nil, voxError(err)
	}
	pal := NewPalette()
	kind := map[int]string{}
	extras := map[int]colourExtras{}
	for _, name := range materials.Keys() {
		v, _ := materials.Get(name)
		for j, entry := range v.([]any) {
			i, ex, err := materialEntry(entry, name, fmt.Sprintf("%s materials.%s[%d]", where, name, j), Version)
			if err != nil {
				return nil, err
			}
			kind[i], extras[i] = name, ex
		}
	}
	used := 0
	for _, c := range w.Cells {
		used = max(used, int(c))
	}
	top := used
	for i := range kind {
		top = max(top, i)
	}
	for i := 1; i <= top; i++ {
		c := w.Palette[i-1]
		k, ok := kind[i]
		if !ok {
			k = "voxel"
		}
		if _, err := pal.Add(fmt.Sprintf("#%02x%02x%02x", c[0], c[1], c[2]), k, extras[i]); err != nil {
			return nil, &Error{err.Error()}
		}
	}
	var hi [3]float64
	for k := range 3 {
		hi[k], _ = pyjson.Number(hiRaw[k])
	}
	grid, err := NewGrid(lo, hi, voxel, pal)
	if err != nil {
		return nil, &Error{err.Error()}
	}
	if len(w.Cells) == 0 {
		return grid, nil
	}
	off, err := gridOffsets(grid.Lo, origin, voxel)
	if err != nil {
		return nil, err
	}
	// The file's (X, Y, Z up) becomes (x, y up, z) with z rising as Y falls.
	sx, sy, sz := w.Size[0], w.Size[1], w.Size[2]
	space := [3]int{sx, sz, sy}
	ymax := w.Corner[1] + sy - 1
	at := [3]int{w.Corner[0] - off[0], w.Corner[2] - off[1], -1 - off[2] - ymax}
	for k := range 3 {
		if at[k] < 0 || at[k]+space[k] > grid.Shape[k] {
			var loM, hiM []float64
			for k := range 3 {
				l := grid.Lo[k] + float64(float64(at[k])*voxel)
				loM = append(loM, pyjson.RF(l))
				hiM = append(hiM, pyjson.RF(l+float64(float64(space[k])*voxel)))
			}
			hiR := make([]any, 3)
			for k := range 3 {
				hiR[k] = pyjson.R(hiRaw[k])
			}
			return nil, &Error{fmt.Sprintf("%s: cubes reach from %s to %s m, outside the layer's bounds %s to %s; "+
				"widen bounds in %s", where, floatList(loM), floatList(hiM), floatList(grid.Lo[:]),
				pyjson.ReprValue(hiR), Source)}
		}
	}
	for x := range sx {
		for y := range sy {
			for z := range sz {
				c := w.Cells[x+sx*(y+sy*z)]
				if c != Air {
					// space[x, z, sy-1-y] = cubes[x, y, z]
					grid.V[grid.Index(at[0]+x, at[1]+z, at[2]+sy-1-y)] = c
				}
			}
		}
	}
	return grid, nil
}

func voxError(err error) error {
	msg := err.Error()
	const p = "voxfile: "
	if len(msg) > len(p) && msg[:len(p)] == p {
		msg = msg[len(p):]
	}
	return &voxErr{msg}
}

// voxErr is a .vox file the kit cannot read (vox_import.VoxError).
type voxErr struct{ msg string }

func (e *voxErr) Error() string { return e.msg }
