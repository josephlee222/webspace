package voxbuild

import (
	"bytes"
	"image"
	"image/png"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

var (
	isoRed  = [3]float64{224, 64, 48}
	isoBlue = [3]float64{48, 96, 224}
)

func isoOf(sx, sy, sz int, at map[[3]int]uint8) *isoCells {
	c := &isoCells{sx: sx, sy: sy, sz: sz, c: make([]uint8, sx*sy*sz)}
	for p, v := range at {
		c.c[(p[0]*sy+p[1])*sz+p[2]] = v
	}
	return c
}

func isoFull(n int) *isoCells {
	c := isoOf(n, n, n, nil)
	for i := range c.c {
		c.c[i] = 1
	}
	return c
}

func draw(t *testing.T, c *isoCells, size int, margin float64) *image.NRGBA {
	t.Helper()
	img, err := c.render([][3]float64{isoRed, isoBlue}, size, margin)
	if err != nil {
		t.Fatal(err)
	}
	return img
}

func near(a uint8, b float64) bool { return math.Abs(float64(a)-b) <= 2 }

func TestPictureOfNothingIsClear(t *testing.T) {
	if box := drawn(draw(t, isoOf(4, 4, 4, nil), 64, isoMargin)); !box.Empty() {
		t.Errorf("drew %v", box)
	}
}

func TestPictureOfOneCube(t *testing.T) {
	img := draw(t, isoFull(1), 128, isoMargin)
	b := drawn(img)
	if x, y := b.Min.X+b.Max.X, b.Min.Y+b.Max.Y; x < 124 || x > 132 || y < 124 || y > 132 {
		t.Errorf("%v is not centred", b)
	}
	mid := (b.Min.X + b.Max.X) / 2
	top, south, east := img.NRGBAAt(mid, b.Min.Y+9), img.NRGBAAt(mid-12, b.Max.Y-10), img.NRGBAAt(mid+12, b.Max.Y-10)
	if !near(top.R, isoRed[0]) || !near(east.R, isoRed[0]*isoShadeEast) || !near(south.R, isoRed[0]*isoShadeSouth) {
		t.Errorf("top %v, east %v, south %v: the light comes from above and the east", top, east, south)
	}
}

func TestPictureNearerCubesCoverFartherOnes(t *testing.T) {
	// Red at the back corner, blue in front: blue where they overlap.
	img := draw(t, isoOf(2, 1, 2, map[[3]int]uint8{{0, 0, 0}: 1, {1, 0, 1}: 2}), 128, isoMargin)
	b := drawn(img)
	if c := img.NRGBAAt((b.Min.X+b.Max.X)/2, (b.Min.Y+b.Max.Y)/2); c.B <= c.R {
		t.Errorf("the middle is %v, want blue", c)
	}
}

func TestPictureFitsOrSaysSo(t *testing.T) {
	if b := drawn(draw(t, isoFull(32), 256, isoMargin)); b.Min.X < 1 || b.Min.Y < 1 || b.Max.X > 255 || b.Max.Y > 255 {
		t.Errorf("%v touches the edge", b)
	}
	if _, err := isoFull(32).render(nil, 16, isoMargin); err == nil || !strings.Contains(err.Error(), "too small") {
		t.Errorf("err = %v", err)
	}
}

func TestBlocksKeepTheHighestCube(t *testing.T) {
	c := isoOf(4, 4, 2, map[[3]int]uint8{{0, 0, 0}: 1, {1, 1, 1}: 2, {2, 2, 0}: 1})
	if c.blocks(6) != c {
		t.Error("a model that fits was changed")
	}
	b := c.blocks(3)
	if b.sx != 2 || b.sy != 2 || b.sz != 1 || b.at(0, 0, 0) != 2 || b.at(1, 1, 0) != 1 || b.at(1, 0, 0) != 0 {
		t.Errorf("blocks = %+v", b)
	}
}

func TestShrinkFillsTheShare(t *testing.T) {
	const size = 96
	img := shrink(draw(t, isoFull(3), size*pictureDetail, 0), size, 0.84)
	b := drawn(img)
	if long := max(b.Dx(), b.Dy()); math.Abs(float64(long)-0.84*size) > 2 {
		t.Errorf("the longer side is %d of %d pixels", long, size)
	}
	if x, y := b.Min.X+b.Max.X, b.Min.Y+b.Max.Y; x < size-3 || x > size+3 || y < size-3 || y > size+3 {
		t.Errorf("%v is not centred", b)
	}
	if c := img.NRGBAAt(size/2, b.Min.Y+12); !near(c.R, isoRed[0]) || !near(c.G, isoRed[1]) || c.A != 255 {
		t.Errorf("the top is %v", c)
	}
	for i := 0; i < len(img.Pix); i += 4 { // edges fade out, they don't darken
		if a := img.Pix[i+3]; a > 8 && float64(img.Pix[i]) < isoRed[0]*isoShadeSouth*isoEdge-8 {
			t.Fatalf("an edge pixel is %v", img.Pix[i:i+4])
		}
	}
}

func TestSamePictureLooksAtPixels(t *testing.T) {
	img := draw(t, isoFull(2), 48, isoMargin)
	encode := func(level png.CompressionLevel) []byte {
		var b bytes.Buffer
		if err := (&png.Encoder{CompressionLevel: level}).Encode(&b, img); err != nil {
			t.Fatal(err)
		}
		return b.Bytes()
	}
	a, b := encode(png.BestCompression), encode(png.NoCompression)
	if bytes.Equal(a, b) || !samePicture(a, b) {
		t.Error("the same pixels in other bytes are another picture")
	}
	img.Pix[0]++
	if samePicture(a, encode(png.BestCompression)) || samePicture(a, []byte("not a png")) {
		t.Error("another picture passes as the same")
	}
}

func TestPictureWritesOnlyChanges(t *testing.T) {
	model := filepath.Join("testdata", "logic", "blueprints", "hut.vox")
	out := filepath.Join(t.TempDir(), "pictures", "hut.png")
	p := Picture{Size: 96, Fill: 0.84}
	if stale, err := p.Write(model, out, true); err != nil || !stale {
		t.Fatalf("check of a missing picture = %v, %v", stale, err)
	}
	if _, err := os.Stat(out); err == nil {
		t.Fatal("check wrote the picture")
	}
	if wrote, err := p.Write(model, out, false); err != nil || !wrote {
		t.Fatalf("first run = %v, %v", wrote, err)
	}
	if again, err := p.Write(model, out, true); err != nil || again {
		t.Errorf("an up-to-date picture = %v, %v", again, err)
	}
	if _, err := (Picture{Size: 8}).Draw(nil); err == nil {
		t.Error("an 8 pixel picture was drawn")
	}
}
