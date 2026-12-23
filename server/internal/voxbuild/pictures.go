package voxbuild

import (
	"bytes"
	"crypto/sha256"
	"errors"
	"fmt"
	"image"
	_ "image/jpeg" // pictures are PNG or JPEG
	"os"
	"path/filepath"
	"regexp"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pieces"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Pictures (docs/voxel-spaces.md, pictures[]): a photo or a drawing on a
// wall, in a frame of cubes. The frame fits the picture's own shape, so a
// source never says how tall a picture is.

const (
	frameVoxel = 0.0625 // metres: the frame's cubes, finer than most walls
	frameDepth = 2      // cubes the frame stands out from the wall
	// pictureGap keeps the picture clear of what is behind it.
	pictureGap = 0.004
	// pixelArtSide: a picture this small is pixel art and keeps its hard edges.
	pixelArtSide = 128
	canvasColour = "#ece7dc" // the sides of a picture without a frame
	// A picture that lights itself still takes some of the room's light.
	litEmissive, litBase = 0.65, 0.35
)

var rePicture = regexp.MustCompile(`^` + contract.PicturePattern + `$`)

// picture is one pictures[] entry, read and measured. Its node sits in the
// middle of the bottom edge, at the back, facing +Z.
type picture struct {
	name  string
	t     []any // Floats
	yaw   float64
	grid  *Grid // frame or canvas; nil for a cut-out picture alone
	mesh  meshed
	lo    [2]float64 // the picture's corners on its plane, metres
	hi    [2]float64
	z     float64
	uv    [4]float64 // u0, v0 (top), u1, v1
	lit   bool
	image *pictureFile
}

// pictureFile is a file several pictures may show.
type pictureFile struct {
	name, mime string
	data       []byte
	w, h       int
	alpha      bool // has see-through pixels
	sum        [32]byte
}

func checkPictures(doc *pyjson.Object, version int, names map[string]bool) error {
	v, ok := doc.Get("pictures")
	if !ok {
		return nil
	}
	if version < 10 {
		return errf("pictures needs %s version 10", Source)
	}
	items, ok := v.([]any)
	if !ok || len(items) > contract.MaxPictures {
		return errf("pictures lists at most %d pictures", contract.MaxPictures)
	}
	for i, x := range items {
		w := fmt.Sprintf("pictures[%d]", i)
		p, ok := x.(*pyjson.Object)
		if !ok {
			return errf("%s must be an object", w)
		}
		if u := sortedUnknown(p, contract.SourcePictureFields); len(u) > 0 {
			return errf("%s: unknown key %s", w, pyjson.ReprString(u[0]))
		}
		name, err := nameCheck(get(p, "name"), w+".name")
		if err != nil {
			return err
		}
		if names[name] {
			return errf("%s.name %s is used twice", w, pyjson.ReprString(name))
		}
		names[name] = true
		if !rePicture.MatchString(strOf(get(p, "file"))) {
			return errf("%s.file is a .png or .jpg in the space's pictures folder, such as pictures/cat.jpg", w)
		}
		if _, err := vec(get(p, "position"), w+".position", 3); err != nil {
			return err
		}
		if y, ok := p.Get("yaw"); ok {
			if _, err := numCheck(y, w+".yaw", false); err != nil {
				return err
			}
		}
		if s, ok := pyjson.Number(get(p, "size")); !ok || !(s >= contract.MinPictureSize && s <= contract.MaxPictureSize) {
			return errf("%s.size is its longer side, %v to %v metres", w, contract.MinPictureSize, contract.MaxPictureSize)
		}
		if f := getOr(p, "frame", ""); f != "" && !reColour.MatchString(strOf(f)) {
			return errf("%s.frame is a colour \"#rrggbb\", or \"\" for none", w)
		}
		if _, ok := getOr(p, "lit", false).(bool); !ok {
			return errf("%s.lit is true or false", w)
		}
	}
	return nil
}

// readPicture reads and decodes a picture's file: one that can't be shown
// fails the build here, not in a visitor's app.
func (sp *Space) readPicture(name, file string) (*pictureFile, error) {
	var data []byte
	var err error
	if strings.HasPrefix(file, "builtin:") {
		lib, lerr := pieces.Default()
		if lerr != nil {
			return nil, lerr
		}
		if data, err = lib.Picture(file); err != nil {
			return nil, errf("picture %s: %s", name, err.Error())
		}
	} else if data, err = os.ReadFile(filepath.Join(sp.Dir, filepath.FromSlash(file))); errors.Is(err, os.ErrNotExist) {
		return nil, errf("picture %s: %s not found", name, file)
	} else if err != nil {
		return nil, err
	}
	if len(data) > contract.MaxPictureBytes {
		return nil, errf("picture %s: %s is over %d MB", name, file, contract.MaxPictureBytes>>20)
	}
	cfg, format, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil {
		return nil, errf("picture %s: %s is not a PNG or JPEG picture", name, file)
	}
	if max(cfg.Width, cfg.Height) > contract.MaxPictureSide || min(cfg.Width, cfg.Height) < 1 {
		return nil, errf("picture %s: %s is %d x %d pixels, over %d a side", name, file, cfg.Width, cfg.Height,
			contract.MaxPictureSide)
	}
	img, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, errf("picture %s: %s is damaged (%v)", name, file, err)
	}
	pf := &pictureFile{name: strings.TrimSuffix(filepath.Base(strings.TrimPrefix(file, "builtin:")), filepath.Ext(file)),
		mime: "image/" + format, data: data, w: cfg.Width, h: cfg.Height, sum: sha256.Sum256(data)}
	if o, ok := img.(interface{ Opaque() bool }); ok {
		pf.alpha = !o.Opaque()
	}
	return pf, nil
}

func (sp *Space) addPictures(doc *pyjson.Object) error {
	files := map[string]*pictureFile{}
	for _, x := range list(doc, "pictures") {
		o := x.(*pyjson.Object)
		name, file := get(o, "name").(string), get(o, "file").(string)
		pf := files[file]
		if pf == nil {
			var err error
			if pf, err = sp.readPicture(name, file); err != nil {
				return err
			}
			files[file] = pf
		}
		p, err := newPicture(name, pf, num(get(o, "size")), strOf(getOr(o, "frame", "")))
		if err != nil {
			return err
		}
		pos := get(o, "position").([]any)
		p.t = floats(pyjson.RF(num(pos[0])), pyjson.RF(num(pos[1])), pyjson.RF(num(pos[2])))
		p.yaw = num(getOr(o, "yaw", pyjson.Float(0)))
		p.lit = getOr(o, "lit", false) == true
		sp.Scene.pictures = append(sp.Scene.pictures, p)
	}
	return nil
}

// newPicture frames pf, its longer side size metres. The opening is a whole,
// even number of cubes each way (so the frame is as wide left and right); what
// that leaves over is cut from the picture's edges, never stretched.
func newPicture(name string, pf *pictureFile, size float64, frame string) (*picture, error) {
	even := func(metres float64) int { return max(2, 2*pyjson.RoundHalfEven(metres/(2*frameVoxel))) }
	wide, tall := size, size
	if pf.w >= pf.h {
		tall = size * float64(pf.h) / float64(pf.w)
	} else {
		wide = size * float64(pf.w) / float64(pf.h)
	}
	w, h := even(wide), even(tall)
	p := &picture{name: name, image: pf, uv: cover(pf.w, pf.h, w, h)}
	border := 0
	if frame != "" {
		border = max(1, pyjson.RoundHalfEven(float64(max(w, h))/20))
	}
	x := float64(float64(w) / 2 * frameVoxel) // rounded, so every processor adds the same
	y := float64(float64(border) * frameVoxel)
	p.lo, p.hi = [2]float64{-x, y}, [2]float64{x, y + float64(float64(h)*frameVoxel)}
	if frame == "" && pf.alpha {
		p.z = pictureGap // a cut-out: nothing behind it but the wall
		return p, nil
	}
	p.z = frameVoxel + pictureGap
	colour, depth := frame, frameDepth
	if frame == "" {
		colour, depth = canvasColour, 1
	}
	pal := NewPalette()
	if _, err := pal.Add(colour, "voxel", colourExtras{}); err != nil {
		return nil, err
	}
	out := x + y // the frame's own half width
	g, err := NewGrid([3]float64{-out, 0, 0}, [3]float64{out, p.hi[1] + y, float64(depth) * frameVoxel}, frameVoxel, pal)
	if err != nil {
		return nil, err
	}
	for ix := range g.Shape[0] {
		for iy := range g.Shape[1] {
			for iz := range g.Shape[2] {
				inside := ix >= border && iy >= border && ix < g.Shape[0]-border && iy < g.Shape[1]-border
				if iz == 0 || !inside {
					g.V[g.Index(ix, iy, iz)] = 1
				}
			}
		}
	}
	p.grid = g
	return p, nil
}

// cover is the part (u0, v0, u1, v1) of a pw x ph picture that fills a w x h
// opening, cut evenly from two edges.
func cover(pw, ph, w, h int) [4]float64 {
	// Compared in whole numbers, so every processor cuts the same edge.
	a, b := pw*h, w*ph
	switch {
	case a > b: // too wide
		cut := float64((1 - float64(b)/float64(a)) / 2)
		return [4]float64{cut, 0, 1 - cut, 1}
	case a < b:
		cut := float64((1 - float64(a)/float64(b)) / 2)
		return [4]float64{0, cut, 1, 1 - cut}
	}
	return [4]float64{0, 0, 1, 1}
}

// pictureAssets are the glTF images, textures and materials pictures add,
// each file and look once.
type pictureAssets struct {
	g         *glbWriter
	images    *[]any
	textures  *[]any
	samplers  *[]any
	materials *[]any
	texture   map[[32]byte]int
	material  map[string]int
	sampler   map[bool]int
}

func (a *pictureAssets) add(p *picture) int {
	key := fmt.Sprintf("%x %t", p.image.sum, p.lit)
	if m, ok := a.material[key]; ok {
		return m
	}
	tex, ok := a.texture[p.image.sum]
	if !ok {
		pixels := max(p.image.w, p.image.h) <= pixelArtSide
		smp, ok := a.sampler[pixels]
		if !ok {
			mag, small := 9729, 9987 // LINEAR, LINEAR_MIPMAP_LINEAR
			if pixels {
				mag, small = 9728, 9986 // NEAREST, NEAREST_MIPMAP_LINEAR
			}
			*a.samplers = append(*a.samplers, pyjson.NewObject("magFilter", pyjson.Int(mag), "minFilter", pyjson.Int(small),
				"wrapS", pyjson.Int(33071), "wrapT", pyjson.Int(33071)))
			smp = len(*a.samplers) - 1
			a.sampler[pixels] = smp
		}
		*a.images = append(*a.images, pyjson.NewObject("name", "picture_"+p.image.name,
			"bufferView", pyjson.Int(a.g.view(p.image.data, 0)), "mimeType", p.image.mime))
		*a.textures = append(*a.textures, pyjson.NewObject("sampler", pyjson.Int(smp), "source", pyjson.Int(len(*a.images)-1)))
		tex = len(*a.textures) - 1
		a.texture[p.image.sum] = tex
	}
	ref := func() *pyjson.Object { return pyjson.NewObject("index", pyjson.Int(tex)) }
	pbr := pyjson.NewObject("baseColorTexture", ref(), "metallicFactor", pyjson.Float(0), "roughnessFactor", pyjson.Float(0.9))
	name := "picture_" + p.image.name
	m := pyjson.NewObject("name", name, "pbrMetallicRoughness", pbr)
	if p.lit {
		m.Set("name", name+"_lit")
		pbr.Set("baseColorFactor", floats(litBase, litBase, litBase, 1))
		m.Set("emissiveFactor", floats(litEmissive, litEmissive, litEmissive))
		m.Set("emissiveTexture", ref())
	}
	if p.image.alpha {
		m.Set("alphaMode", "MASK")
	}
	*a.materials = append(*a.materials, m)
	a.material[key] = len(*a.materials) - 1
	return len(*a.materials) - 1
}

// quad is the picture itself, two triangles facing +Z.
func (p *picture) quad(g *glbWriter, material int) *pyjson.Object {
	x0, y0, x1, y1, z := p.lo[0], p.lo[1], p.hi[0], p.hi[1], p.z
	pos := []float64{x0, y0, z, x1, y0, z, x1, y1, z, x0, y1, z}
	for i, v := range pos {
		pos[i] = pyjson.RF(v)
	}
	attrs := pyjson.NewObject(
		"POSITION", pyjson.Int(g.floats(pos, 3, "VEC3", true)),
		"NORMAL", pyjson.Int(g.floats([]float64{0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1}, 3, "VEC3", false)),
		"TEXCOORD_0", pyjson.Int(g.floats([]float64{p.uv[0], p.uv[3], p.uv[2], p.uv[3], p.uv[2], p.uv[1], p.uv[0], p.uv[1]},
			2, "VEC2", false)))
	return pyjson.NewObject("attributes", attrs, "indices", pyjson.Int(g.indices([]uint32{0, 1, 2, 0, 2, 3})),
		"material", pyjson.Int(material))
}

// pictureTriangles is what a picture adds besides its frame.
const pictureTriangles = 2
