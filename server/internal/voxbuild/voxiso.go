package voxbuild

import (
	"bytes"
	"fmt"
	"image"
	"image/png"
	"math"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"github.com/josephlee222/webspace/server/internal/voxfile"
)

// Isometric pictures of .vox models: blueprints (drawn on every build), and
// the editor's stamps and templates (`wsd picture`, picture.go). The same
// pixels on every machine, so a picture is only written again when it changed.

// Thumbnails go to blueprints/thumbs/<name>.png, ThumbSize pixels square.
const (
	BlueprintDir = "blueprints"
	ThumbDir     = "thumbs"
	ThumbSize    = 256
)

const (
	isoShadeTop   = 1.0
	isoShadeEast  = 0.80
	isoShadeSouth = 0.64
	isoEdge       = 0.82
	isoSuper      = 2
	isoMargin     = 0.06
)

// isoCells are canvas cells: (x, y up, z) colour indexes, 0 air.
type isoCells struct {
	sx, sy, sz int
	c          []uint8 // [(x*sy + y)*sz + z]
}

func (c *isoCells) at(x, y, z int) uint8 {
	if x < 0 || y < 0 || z < 0 || x >= c.sx || y >= c.sy || z >= c.sz {
		return 0
	}
	return c.c[(x*c.sy+y)*c.sz+z]
}

// voxCells reads a .vox file as canvas cells and its palette:
// canvas cell (x, y, z) is file cube (x, size_y - 1 - z, y).
func voxCells(data []byte) (*isoCells, [][3]float64, error) {
	w, err := voxfile.Read(data)
	if err != nil {
		return nil, nil, err
	}
	fx, fy, fz := w.Size[0], w.Size[1], w.Size[2]
	if w.Count() == 0 {
		fx, fy, fz = 0, 0, 0
	}
	cells := &isoCells{sx: fx, sy: fz, sz: fy, c: make([]uint8, fx*fy*fz)}
	for x := 0; x < cells.sx; x++ {
		for y := 0; y < cells.sy; y++ {
			for z := 0; z < cells.sz; z++ {
				cells.c[(x*cells.sy+y)*cells.sz+z] = w.At(x, fy-1-z, y)
			}
		}
	}
	pal := make([][3]float64, len(w.Palette))
	for i, p := range w.Palette {
		pal[i] = [3]float64{float64(p[0]), float64(p[1]), float64(p[2])}
	}
	return cells, pal, nil
}

// crop cuts the cells to the box round their blocks (unchanged when empty).
func (c *isoCells) crop() *isoCells {
	lo := [3]int{math.MaxInt, math.MaxInt, math.MaxInt}
	hi := [3]int{-1, -1, -1}
	for x := 0; x < c.sx; x++ {
		for y := 0; y < c.sy; y++ {
			for z := 0; z < c.sz; z++ {
				if c.at(x, y, z) != 0 {
					p := [3]int{x, y, z}
					for k := range 3 {
						lo[k], hi[k] = min(lo[k], p[k]), max(hi[k], p[k]+1)
					}
				}
			}
		}
	}
	if hi[0] < 0 {
		return c
	}
	out := &isoCells{sx: hi[0] - lo[0], sy: hi[1] - lo[1], sz: hi[2] - lo[2]}
	out.c = make([]uint8, out.sx*out.sy*out.sz)
	for x := 0; x < out.sx; x++ {
		for y := 0; y < out.sy; y++ {
			for z := 0; z < out.sz; z++ {
				out.c[(x*out.sy+y)*out.sz+z] = c.at(x+lo[0], y+lo[1], z+lo[2])
			}
		}
	}
	return out
}

// isoSprites are one cube's three face masks in a (2a, 2a) box: 1 inside
// a face, isoEdge on its border, 0 outside. Faces in
// drawing order: top, east, south.
func isoSprites(a int) [3][]float64 {
	n := 2 * a
	h := float64(a / 2)
	af := float64(a)
	var masks [3][]bool
	for f := range masks {
		masks[f] = make([]bool, n*n)
	}
	for y := range n {
		for x := range n {
			xs, ys := float64(x)+0.5, float64(y)+0.5
			top := math.Abs(xs-af)/af+math.Abs(ys-h)/h <= 1.0
			left := h + float64(float64(xs/af)*h)
			right := float64(2*h) - float64(float64((xs-af)/af)*h)
			south := xs < af && ys >= left && ys < left+af && !top
			east := xs >= af && ys >= right && ys < right+af && !top
			masks[0][y*n+x], masks[1][y*n+x], masks[2][y*n+x] = top, east, south
		}
	}
	var out [3][]float64
	for f, m := range masks {
		out[f] = make([]float64, n*n)
		for y := range n {
			for x := range n {
				if !m[y*n+x] {
					continue
				}
				inner := (y == 0 || m[(y-1)*n+x]) && (y == n-1 || m[(y+1)*n+x]) &&
					(x == 0 || m[y*n+x-1]) && (x == n-1 || m[y*n+x+1])
				if inner {
					out[f][y*n+x] = 1.0
				} else {
					out[f][y*n+x] = isoEdge
				}
			}
		}
	}
	return out
}

type isoPoint struct {
	x, y, z int
	faces   [3]bool // top, east, south show
}

// render draws the cells into a size x size RGBA picture, straight alpha,
// margin (a share of the size) kept clear on each side.
func (c *isoCells) render(colours [][3]float64, size int, margin float64) (*image.NRGBA, error) {
	w, h := size, size
	if len(colours) == 0 {
		colours = [][3]float64{{255, 255, 255}}
	}
	out := image.NewNRGBA(image.Rect(0, 0, w, h))
	var pts []isoPoint
	for x := 0; x < c.sx; x++ {
		for y := 0; y < c.sy; y++ {
			for z := 0; z < c.sz; z++ {
				if c.at(x, y, z) == 0 {
					continue
				}
				f := [3]bool{c.at(x, y+1, z) == 0, c.at(x+1, y, z) == 0, c.at(x, y, z+1) == 0}
				if f[0] || f[1] || f[2] {
					pts = append(pts, isoPoint{x, y, z, f})
				}
			}
		}
	}
	slices.SortStableFunc(pts, func(p, q isoPoint) int { return (p.x + p.y + p.z) - (q.x + q.y + q.z) })
	if len(pts) == 0 {
		return out, nil
	}
	spanX := c.sx + c.sz
	spanY := float64(float64(c.sx+c.sz)/2) + float64(c.sy)
	W, H := w*isoSuper, h*isoSuper
	fit := 1 - float64(2*margin)
	a := int(min(float64(float64(W)*fit)/float64(spanX), float64(float64(H)*fit)/spanY))
	a -= a % 2
	if a < 2 {
		return nil, fmt.Errorf("%dx%d pixels is too small for a %dx%dx%d model", w, h, c.sx, c.sy, c.sz)
	}
	sprites := isoSprites(a)
	shade := [3]float64{isoShadeTop, isoShadeEast, isoShadeSouth}
	ox := float64(float64(W-spanX*a)/2) + float64(c.sz*a)
	oy := float64(float64(float64(H)-float64(spanY*float64(a)))/2) + float64(c.sy*a)
	cw, ch := W+2*a, H+2*a
	canvas := make([]float64, cw*ch*4)
	n := 2 * a
	for _, p := range pts {
		x0 := int(math.RoundToEven(ox+float64((p.x-p.z-1)*a))) + a
		y0 := int(math.RoundToEven(oy+float64((p.x+p.z)*(a/2))-float64((p.y+1)*a))) + a
		ci := int(c.at(p.x, p.y, p.z)) - 1
		base := colours[min(max(ci, 0), len(colours)-1)]
		for f := range 3 {
			if !p.faces[f] {
				continue
			}
			m := sprites[f]
			for yy := range n {
				for xx := range n {
					v := m[yy*n+xx]
					if v <= 0 {
						continue
					}
					px, py := x0+xx, y0+yy
					if px < 0 || py < 0 || px >= cw || py >= ch {
						continue
					}
					o := (py*cw + px) * 4
					for k := range 3 {
						canvas[o+k] = float64(base[k]*shade[f]) * v
					}
					canvas[o+3] = 255
				}
			}
		}
	}
	for y := range h {
		for x := range w {
			var col [3]float64
			var sumA float64
			for dy := range isoSuper {
				for dx := range isoSuper {
					o := ((a+y*isoSuper+dy)*cw + a + x*isoSuper + dx) * 4
					av := canvas[o+3]
					sumA += av
					for k := range 3 {
						col[k] += float64(canvas[o+k] * av)
					}
				}
			}
			o := out.PixOffset(x, y)
			div := max(sumA, 1e-9)
			for k := range 3 {
				out.Pix[o+k] = clampByte(math.RoundToEven(col[k] / div))
			}
			out.Pix[o+3] = clampByte(math.RoundToEven(sumA / (isoSuper * isoSuper)))
		}
	}
	return out, nil
}

func clampByte(v float64) uint8 {
	return uint8(min(max(v, 0), 255))
}

// Thumbnail is a .vox file's isometric picture as a PNG in the file's own
// colours, fitted to its blocks.
func Thumbnail(data []byte, size int) ([]byte, error) {
	img, err := thumbnailImage(data, size)
	if err != nil {
		return nil, err
	}
	return encodePNG(img)
}

func encodePNG(img image.Image) ([]byte, error) {
	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

func thumbnailImage(data []byte, size int) (*image.NRGBA, error) {
	cells, pal, err := voxCells(data)
	if err != nil {
		return nil, err
	}
	return cells.crop().render(pal, size, isoMargin)
}

// samePicture reports whether two PNGs hold the same pixels (straight
// RGBA), so a picture is not written again for its
// encoder's sake.
func samePicture(a, b []byte) bool {
	ia, err1 := png.Decode(bytes.NewReader(a))
	ib, err2 := png.Decode(bytes.NewReader(b))
	if err1 != nil || err2 != nil || ia.Bounds() != ib.Bounds() {
		return false
	}
	r := ia.Bounds()
	for y := r.Min.Y; y < r.Max.Y; y++ {
		for x := r.Min.X; x < r.Max.X; x++ {
			if nrgba(ia, x, y) != nrgba(ib, x, y) {
				return false
			}
		}
	}
	return true
}

func nrgba(img image.Image, x, y int) [4]uint8 {
	if n, ok := img.(*image.NRGBA); ok {
		o := n.PixOffset(x, y)
		return [4]uint8(n.Pix[o : o+4])
	}
	c := image.NewNRGBA(image.Rect(0, 0, 1, 1))
	c.Set(0, 0, img.At(x, y))
	return [4]uint8(c.Pix[:4])
}

// Thumbnails writes blueprints/thumbs/<name>.png for every blueprints/*.vox
// of a space folder and removes pictures whose blueprint is gone. It returns
// the pictures it changed, slash paths inside the folder; a picture with the
// same pixels is left alone. check changes nothing on disk.
func Thumbnails(dir string, check bool) ([]string, error) {
	src := filepath.Join(dir, BlueprintDir)
	outDir := filepath.Join(src, ThumbDir)
	entries, err := os.ReadDir(src)
	if err != nil && !os.IsNotExist(err) {
		return nil, err
	}
	want := map[string][]byte{}
	var names []string
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".vox") {
			continue
		}
		data, err := os.ReadFile(filepath.Join(src, e.Name()))
		if err != nil {
			return nil, err
		}
		pic, err := Thumbnail(data, ThumbSize)
		if err != nil {
			return nil, fmt.Errorf("%s/%s: %w", BlueprintDir, e.Name(), err)
		}
		name := strings.TrimSuffix(e.Name(), ".vox") + ".png"
		want[name] = pic
		names = append(names, name)
	}
	var changed []string
	for _, name := range names {
		p := filepath.Join(outDir, name)
		if old, err := os.ReadFile(p); err == nil && samePicture(old, want[name]) {
			continue
		}
		changed = append(changed, BlueprintDir+"/"+ThumbDir+"/"+name)
		if check {
			continue
		}
		if err := os.MkdirAll(outDir, 0o755); err != nil {
			return nil, err
		}
		if err := os.WriteFile(p, want[name], 0o644); err != nil {
			return nil, err
		}
	}
	old, _ := os.ReadDir(outDir)
	for _, e := range old {
		if !e.IsDir() && strings.HasSuffix(e.Name(), ".png") && want[e.Name()] == nil {
			if !check {
				if err := os.Remove(filepath.Join(outDir, e.Name())); err != nil {
					return nil, err
				}
			}
			changed = append(changed, BlueprintDir+"/"+ThumbDir+"/"+e.Name())
		}
	}
	return changed, nil
}
