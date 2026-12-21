package voxbuild

import (
	"fmt"
	"image"
	"math"
	"os"
	"path/filepath"
)

// Picture is how `wsd picture` draws one .vox model.
type Picture struct {
	Size int // pixels, square
	// Fill (0 to 1): the model's longer side fills this share of the
	// picture. 0 draws whole pixels a cube with a margin round it, as
	// blueprints are; that leaves a small model tiny in a small picture, so
	// Fill draws it pictureDetail times bigger, cuts it to the model and
	// shrinks it with an area filter.
	Fill float64
	// Cubes draws a wide model (x + z over this many cubes) in bigger
	// blocks. 0 draws every cube.
	Cubes int
}

const pictureDetail = 4

// Draw is the model's picture as a PNG.
func (p Picture) Draw(vox []byte) ([]byte, error) {
	if p.Size < 16 || p.Size > 2048 || p.Fill < 0 || p.Fill > 1 || p.Cubes < 0 {
		return nil, fmt.Errorf("a picture is 16 to 2048 pixels, filled 0 to 1")
	}
	cells, pal, err := voxCells(vox)
	if err != nil {
		return nil, err
	}
	cells = cells.crop()
	if p.Cubes > 0 {
		cells = cells.blocks(p.Cubes)
	}
	if p.Fill == 0 {
		img, err := cells.render(pal, p.Size, isoMargin)
		if err != nil {
			return nil, err
		}
		return encodePNG(img)
	}
	big, err := cells.render(pal, p.Size*pictureDetail, 0)
	if err != nil {
		return nil, err
	}
	return encodePNG(shrink(big, p.Size, p.Fill))
}

// Write draws the .vox file at model into the picture file at out and says
// whether that changed it: a file with the same pixels is left alone.
// check draws and compares only.
func (p Picture) Write(model, out string, check bool) (bool, error) {
	vox, err := os.ReadFile(model)
	if err != nil {
		return false, err
	}
	pic, err := p.Draw(vox)
	if err != nil {
		return false, fmt.Errorf("%s: %w", model, err)
	}
	if old, err := os.ReadFile(out); err == nil && samePicture(old, pic) {
		return false, nil
	}
	if check {
		return true, nil
	}
	if err := os.MkdirAll(filepath.Dir(out), 0o755); err != nil {
		return false, err
	}
	return true, os.WriteFile(out, pic, 0o644)
}

// blocks is the cells in blocks of f x f x f, the smallest f with x + z in
// at most `most` blocks. A block's highest filled cube gives its colour.
func (c *isoCells) blocks(most int) *isoCells {
	f := max(1, (c.sx+c.sz+most-1)/most)
	if f == 1 {
		return c
	}
	up := func(n int) int { return (n + f - 1) / f }
	out := &isoCells{sx: up(c.sx), sy: up(c.sy), sz: up(c.sz)}
	out.c = make([]uint8, out.sx*out.sy*out.sz)
	pick := func(x, y, z int) uint8 {
		for dy := f - 1; dy >= 0; dy-- {
			for dx := range f {
				for dz := range f {
					if v := c.at(x*f+dx, y*f+dy, z*f+dz); v != 0 {
						return v
					}
				}
			}
		}
		return 0
	}
	for x := range out.sx {
		for y := range out.sy {
			for z := range out.sz {
				out.c[(x*out.sy+y)*out.sz+z] = pick(x, y, z)
			}
		}
	}
	return out
}

// shrink cuts img to what is drawn on it and area-filters that into a
// size x size picture, its longer side filling `fill` of it.
func shrink(img *image.NRGBA, size int, fill float64) *image.NRGBA {
	out := image.NewNRGBA(image.Rect(0, 0, size, size))
	box := drawn(img)
	if box.Empty() {
		return out
	}
	w, h := box.Dx(), box.Dy()
	side := int(math.Ceil(float64(max(w, h)) / fill))
	x0, y0 := (side-w)/2, (side-h)/2
	step := float64(side) / float64(size)
	// Columns first, then rows; colours premultiplied, so edges don't darken.
	rows := make([][4]float64, size*h)
	for y := range h {
		for i := range size {
			var sum [4]float64
			eachCovered(i, step, side, func(j int, share float64) {
				if j < x0 || j >= x0+w {
					return
				}
				o := img.PixOffset(box.Min.X+j-x0, box.Min.Y+y)
				a := float64(img.Pix[o+3])
				for k := range 3 {
					sum[k] += float64(float64(float64(img.Pix[o+k])*a/255) * share)
				}
				sum[3] += float64(a * share)
			})
			rows[y*size+i] = sum
		}
	}
	for i := range size {
		for x := range size {
			var sum [4]float64
			eachCovered(i, step, side, func(j int, share float64) {
				if j < y0 || j >= y0+h {
					return
				}
				for k, v := range rows[(j-y0)*size+x] {
					sum[k] += float64(v * share)
				}
			})
			o := out.PixOffset(x, i)
			if sum[3] > 0 {
				for k := range 3 {
					out.Pix[o+k] = clampByte(math.RoundToEven(sum[k] / (sum[3] / 255)))
				}
			}
			out.Pix[o+3] = clampByte(math.RoundToEven(sum[3]))
		}
	}
	return out
}

// eachCovered calls fn with the input pixels output pixel i covers (step
// input pixels wide) and the share of it each one fills.
func eachCovered(i int, step float64, n int, fn func(j int, share float64)) {
	a, b := float64(float64(i)*step), float64(float64(i+1)*step)
	for j := int(a); j < min(int(math.Ceil(b)), n); j++ {
		fn(j, (min(b, float64(j+1))-max(a, float64(j)))/step)
	}
}

// drawn is the box round the pixels that are not clear.
func drawn(img *image.NRGBA) image.Rectangle {
	var box image.Rectangle
	b := img.Bounds()
	for y := b.Min.Y; y < b.Max.Y; y++ {
		for x := b.Min.X; x < b.Max.X; x++ {
			if img.Pix[img.PixOffset(x, y)+3] != 0 {
				box = box.Union(image.Rect(x, y, x+1, y+1))
			}
		}
	}
	return box
}
