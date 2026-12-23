package pieces

import (
	"encoding/json"
	"fmt"
	"strings"

	"github.com/josephlee222/webspace/server/internal/pyjson"
	"github.com/josephlee222/webspace/server/internal/voxfile"
)

// Font is the block font (font.json): a letter's rows of '#' and '.', top to
// bottom, all Height rows high. The sample generators (voxfont.py) and the
// app's piece previews read the same file.
type Font struct {
	Format string              `json:"format"`
	Height int                 `json:"height"`
	Glyphs map[string][]string `json:"glyphs"`
}

func loadFont(data []byte) (*Font, error) {
	var f Font
	if err := json.Unmarshal(data, &f); err != nil {
		return nil, fmt.Errorf("%s: %v", fontFile, err)
	}
	if f.Format != FontFormat || f.Height < 1 || len(f.Glyphs) == 0 {
		return nil, errf("%s: format must be %s with a height and glyphs", fontFile, pyjson.ReprString(FontFormat))
	}
	for ch, rows := range f.Glyphs {
		if len([]rune(ch)) != 1 || len(rows) != f.Height {
			return nil, errf("%s: glyph %s must be one letter of %d rows", fontFile, pyjson.ReprString(ch), f.Height)
		}
	}
	return &f, nil
}

// missing is the first letter of text the font does not have, or "".
func (f *Font) missing(text string) string {
	for _, ch := range strings.ToUpper(text) {
		if _, ok := f.Glyphs[string(ch)]; !ok {
			return string(ch)
		}
	}
	return ""
}

// rows is the text as Height rows of '#' and '.', one blank column between
// letters.
func (f *Font) rows(text string) []string {
	rows := make([]string, f.Height)
	for i, ch := range []rune(strings.ToUpper(text)) {
		g := f.Glyphs[string(ch)]
		for r := range rows {
			if i > 0 {
				rows[r] += "."
			}
			rows[r] += g[r]
		}
	}
	return rows
}

func intList(v any, n int) ([]int, bool) {
	l, ok := v.([]any)
	if !ok || len(l) != n {
		return nil, false
	}
	out := make([]int, n)
	for i, x := range l {
		k, ok := x.(pyjson.Int)
		if !ok {
			return nil, false
		}
		out[i] = int(k)
	}
	return out, true
}

type modelBox struct {
	lo, hi []int
	colour any
}

func modelBoxes(v any, w string) ([]modelBox, error) {
	var out []modelBox
	for _, bv := range objList(v) {
		b, ok := bv.([]any)
		var lo, hi []int
		ok2, ok3 := false, false
		if ok && len(b) == 3 {
			lo, ok2 = intList(b[0], 3)
			hi, ok3 = intList(b[1], 3)
		}
		if !ok || len(b) != 3 || !ok2 || !ok3 {
			return nil, errf("%s: a $model box is [[x, y, z], [x, y, z], colour] in cubes", w)
		}
		for a := range 3 {
			if hi[a]-lo[a] > ModelMaxSide {
				return nil, errf("%s: a $model is at most %d cubes a side", w, ModelMaxSide)
			}
		}
		out = append(out, modelBox{lo, hi, b[2]})
	}
	return out, nil
}

// modelTiles repeats a few boxes over an area (spikes, a lava crust): as many
// whole tiles as fit between lo and hi, in the middle of it, or with "clip"
// from lo on, cut off where the area ends.
func modelTiles(v any, w string, fill func(lo, hi []int, c any) error) error {
	t, _ := v.(*pyjson.Object)
	lo, ok1 := intList(get(t, "lo"), 3)
	hi, ok2 := intList(get(t, "hi"), 3)
	every, ok3 := intList(get(t, "every"), 2)
	if !ok1 || !ok2 || !ok3 || every[0] < 1 || every[1] < 1 || hi[0]-lo[0] > ModelMaxSide || hi[2]-lo[2] > ModelMaxSide {
		return errf("%s: $model tiles are {\"lo\", \"hi\", \"every\": [x, z], \"clip\", \"boxes\"} in cubes, at most %d a side", w, ModelMaxSide)
	}
	boxes, err := modelBoxes(get(t, "boxes"), w)
	if err != nil {
		return err
	}
	nx, nz := max(0, hi[0]-lo[0])/every[0], max(0, hi[2]-lo[2])/every[1]
	x0, z0 := lo[0]+(hi[0]-lo[0]-nx*every[0])/2, lo[2]+(hi[2]-lo[2]-nz*every[1])/2
	xEnd, zEnd := 1<<30, 1<<30
	if get(t, "clip") == true {
		nx, nz = nx+1, nz+1
		x0, z0, xEnd, zEnd = lo[0], lo[2], hi[0], hi[2]
	}
	for i := range nx {
		for k := range nz {
			x, z := x0+i*every[0], z0+k*every[1]
			for _, b := range boxes {
				if err := fill([]int{x + b.lo[0], lo[1] + b.lo[1], z + b.lo[2]},
					[]int{min(x+b.hi[0], xEnd), lo[1] + b.hi[1], min(z+b.hi[2], zEnd)}, b.colour); err != nil {
					return err
				}
			}
		}
	}
	return nil
}

// modelRing is a flat ring (or a disc, inner 0) around the corner at at.
func modelRing(v any, w string, fill func(lo, hi []int, c any) error) error {
	r, _ := v.(*pyjson.Object)
	at, ok1 := intList(get(r, "at"), 3)
	size, ok2 := intList([]any{get(r, "outer"), get(r, "inner"), get(r, "height")}, 3)
	if !ok1 || !ok2 || size[0] < 1 || size[0] > ModelMaxSide/2 || size[2] < 1 || size[2] > ModelMaxSide {
		return errf("%s: a $model ring is {\"at\", \"outer\", \"inner\", \"height\", \"colour\"} in cubes, outer at most %d", w,
			ModelMaxSide/2)
	}
	out, in := size[0], max(0, size[1])
	for x := -out; x < out; x++ {
		for z := -out; z < out; z++ {
			// Twice the distance from the ring's corner to the cube's middle.
			d := (2*x+1)*(2*x+1) + (2*z+1)*(2*z+1)
			if d >= 4*out*out || d < 4*in*in {
				continue
			}
			if err := fill([]int{at[0] + x, at[1], at[2] + z}, []int{at[0] + x + 1, at[1] + size[2], at[2] + z + 1},
				get(r, "colour")); err != nil {
				return err
			}
		}
	}
	return nil
}

// makeModel is a generated model: boxes and block letters of cubes in a
// palette. It writes the .vox into models and returns the fields (file, voxel, bounds, materials)
// a prop or a set model needs.
func makeModel(font *Font, specV any, file string, models map[string][]byte, w string) (*pyjson.Object, error) {
	spec, _ := specV.(*pyjson.Object)
	if spec == nil || unknownKey(spec, []string{"voxel", "colours", "materials", "boxes", "tiles", "rings", "letters"}) != "" {
		return nil, errf("%s: a $model has voxel, colours, materials, boxes, tiles, rings and letters", w)
	}
	voxelV := get(spec, "voxel")
	voxel, ok := pyjson.Number(voxelV)
	okVoxel := false
	for _, m := range modelVoxels {
		if ok && voxel == m {
			okVoxel = true
		}
	}
	if !okVoxel {
		return nil, errf("%s: a $model's voxel is one of 0.0625, 0.125, 0.25, 0.5, 1.0", w)
	}
	colours, isList := get(spec, "colours").([]any)
	bad := !isList || len(colours) < 1 || len(colours) > 255
	for _, c := range colours {
		if !reColour.MatchString(strOf(c)) {
			bad = true
		}
	}
	if bad {
		return nil, errf("%s: a $model lists its colours as \"#rrggbb\"", w)
	}
	cells := map[[3]int]uint8{}
	fill := func(lo, hi []int, cv any) error {
		c, ok := cv.(pyjson.Int)
		if !ok || c < 1 || int(c) > len(colours) {
			return errf("%s: a $model box's colour is a number of its colours, from 1", w)
		}
		for x := lo[0]; x < hi[0]; x++ {
			for y := lo[1]; y < hi[1]; y++ {
				for z := lo[2]; z < hi[2]; z++ {
					cells[[3]int{x, y, z}] = uint8(c)
				}
			}
		}
		return nil
	}
	// Rings first: a disc is the ground that boxes and letters are painted on.
	for _, rv := range objList(get(spec, "rings")) {
		if err := modelRing(rv, w, fill); err != nil {
			return nil, err
		}
	}
	boxes, err := modelBoxes(get(spec, "boxes"), w)
	if err != nil {
		return nil, err
	}
	for _, b := range boxes {
		if err := fill(b.lo, b.hi, b.colour); err != nil {
			return nil, err
		}
	}
	if tv, ok := spec.Get("tiles"); ok {
		if err := modelTiles(tv, w, fill); err != nil {
			return nil, err
		}
	}
	if lv, ok := spec.Get("letters"); ok {
		lt, _ := lv.(*pyjson.Object)
		if lt == nil || unknownKey(lt, []string{"text", "colour", "at", "depth", "plane", "centre"}) != "" {
			return nil, errf("%s: $model letters have text, colour, at, depth, plane and centre", w)
		}
		textV, has := lt.Get("text")
		if !has {
			textV = ""
		}
		text, isStr := textV.(string)
		if !isStr || font.missing(text) != "" {
			return nil, errf("%s: block letters have A to Z, 0 to 9 and spaces", w)
		}
		c, has := lt.Get("colour")
		if !has {
			c = pyjson.Int(1)
		}
		atV, has := lt.Get("at")
		if !has {
			atV = []any{pyjson.Int(0), pyjson.Int(0), pyjson.Int(0)}
		}
		depthV, has := lt.Get("depth")
		if !has {
			depthV = pyjson.Int(1)
		}
		plane, has := lt.Get("plane")
		if !has {
			plane = "up"
		}
		at, okAt := intList(atV, 3)
		depth, okDepth := depthV.(pyjson.Int)
		if !okAt || !okDepth || depth < 1 || (plane != "up" && plane != "flat") {
			return nil, errf("%s: $model letters need at [x, y, z] in cubes, depth from 1 and plane up or flat", w)
		}
		var rows []string
		if text != "" {
			rows = font.rows(text)
		}
		width := 0
		if len(rows) > 0 {
			width = len(rows[0])
		}
		x0 := at[0]
		if centre, has := lt.Get("centre"); !has || pyjson.Truthy(centre) {
			x0 = at[0] - pyFloorDiv(width, 2)
		}
		d := int(depth)
		for ri, row := range rows {
			for col, ch := range row {
				if ch != '#' {
					continue
				}
				x := x0 + col
				var err error
				if plane == "up" {
					y := at[1] + (font.Height - 1 - ri)
					err = fill([]int{x, y, at[2]}, []int{x + 1, y + 1, at[2] + d}, c)
				} else {
					z := at[2] + ri
					err = fill([]int{x, at[1], z}, []int{x + 1, at[1] + d, z + 1}, c)
				}
				if err != nil {
					return nil, err
				}
			}
		}
	}
	if len(cells) == 0 {
		return nil, errf("%s: a $model has no cubes", w)
	}
	lo := [3]int{1 << 30, 1 << 30, 1 << 30}
	hi := [3]int{-1 << 30, -1 << 30, -1 << 30}
	for k := range cells {
		for a := range 3 {
			lo[a] = min(lo[a], k[a])
			hi[a] = max(hi[a], k[a]+1)
		}
	}
	size := [3]int{hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]}
	if max(size[0], size[1], size[2]) > ModelMaxSide {
		return nil, errf("%s: a $model is at most %d cubes a side", w, ModelMaxSide)
	}
	sx, sy, sz := size[0], size[1], size[2]
	// File axes (X, Y, Z up) are the space's (x, -z, y), as grid_to_vox.
	world := &voxfile.World{Size: [3]int{sx, sz, sy}, Corner: [3]int{lo[0], -lo[2] - sz, lo[1]},
		Cells: make([]uint8, sx*sy*sz)}
	for k, c := range cells {
		x, y, z := k[0]-lo[0], k[1]-lo[1], k[2]-lo[2]
		j := sz - 1 - z
		world.Cells[x+sx*(j+sz*y)] = c
	}
	for i := range world.Palette {
		world.Palette[i] = [4]uint8{0, 0, 0, 255}
	}
	for i, c := range colours {
		h := strOf(c)
		world.Palette[i] = [4]uint8{hexByte(h[1:3]), hexByte(h[3:5]), hexByte(h[5:7]), 255}
	}
	models[file] = voxfile.Write(world)
	bound := func(v int) any {
		if n, isInt := voxelV.(pyjson.Int); isInt {
			return pyjson.R(pyjson.Int(int64(v) * int64(n)))
		}
		return pyjson.Float(pyjson.RF(float64(v) * voxel))
	}
	out := pyjson.NewObject("file", file, "voxel", voxelV, "bounds", pyjson.NewObject(
		"lo", []any{bound(lo[0]), bound(lo[1]), bound(lo[2])},
		"hi", []any{bound(hi[0]), bound(hi[1]), bound(hi[2])}))
	if m, ok := spec.Get("materials"); ok && pyjson.Truthy(m) {
		out.Set("materials", m)
	}
	return out, nil
}

// pyFloorDiv is a / b rounded down.
func pyFloorDiv(a, b int) int {
	q := a / b
	if (a%b != 0) && ((a < 0) != (b < 0)) {
		q--
	}
	return q
}

func hexByte(s string) uint8 {
	var v uint8
	for _, c := range strings.ToLower(s) {
		v <<= 4
		switch {
		case c >= '0' && c <= '9':
			v |= uint8(c - '0')
		case c >= 'a' && c <= 'f':
			v |= uint8(c-'a') + 10
		}
	}
	return v
}
