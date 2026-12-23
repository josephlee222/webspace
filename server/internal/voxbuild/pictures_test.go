package voxbuild

import (
	"bytes"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/pieces"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// pictureSpace is a small space with these pictures[] and pictures/ files.
func pictureSpace(t *testing.T, pictures string, files map[string][]byte) string {
	t.Helper()
	lib, err := pieces.Default()
	if err != nil {
		t.Fatal(err)
	}
	dir := exampleSpace(t, lib, "spawn")
	doc, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	doc.Set("version", pyjson.Int(10))
	v, err := pyjson.Parse([]byte(pictures))
	if err != nil {
		t.Fatal(err)
	}
	doc.Set("pictures", v)
	if err := os.WriteFile(filepath.Join(dir, Source), pyjson.Indent(doc, 2), 0o644); err != nil {
		t.Fatal(err)
	}
	for name, data := range files {
		p := filepath.Join(dir, "pictures", name)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, data, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	return dir
}

func pngOf(t *testing.T, w, h int, c color.Color) []byte {
	t.Helper()
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	for i := range w * h {
		img.Set(i%w, i/w, c)
	}
	var b bytes.Buffer
	if err := png.Encode(&b, img); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

func jpegOf(t *testing.T, w, h int) []byte {
	t.Helper()
	var b bytes.Buffer
	if err := jpeg.Encode(&b, image.NewGray(image.Rect(0, 0, w, h)), nil); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

func TestPicturesGoIntoTheScene(t *testing.T) {
	photo := jpegOf(t, 300, 200)
	dir := pictureSpace(t, `[
		{"name": "a", "file": "pictures/photo.jpg", "position": [0, 1, 0], "yaw": 90, "size": 2, "frame": "#6e4c35"},
		{"name": "b", "file": "pictures/photo.jpg", "position": [3, 1, 0], "size": 1, "lit": true},
		{"name": "c", "file": "pictures/sticker.png", "position": [6, 1, 0], "size": 1},
		{"name": "d", "file": "builtin:hills", "position": [9, 1, 0], "size": 3, "frame": "#ffffff"}]`,
		map[string][]byte{"photo.jpg": photo, "sticker.png": pngOf(t, 64, 64, color.NRGBA{200, 10, 10, 90})})
	sp, err := Build(dir)
	if err != nil {
		t.Fatal(err)
	}
	glb, err := sp.SceneGLB()
	if err != nil {
		t.Fatal(err)
	}
	if n := bytes.Count(glb, photo); n != 1 {
		t.Errorf("a photo hung twice is in the file %d times", n)
	}
	for _, want := range []string{`"mimeType":"image/jpeg"`, `"emissiveTexture"`, `"alphaMode":"MASK"`, `"name":"a_picture"`} {
		if !bytes.Contains(glb, []byte(want)) {
			t.Errorf("no %s in the scene", want)
		}
	}
	pics := sp.Scene.pictures
	if len(pics) != 4 || pics[2].grid != nil || pics[1].grid.Shape[2] != 1 || pics[0].grid.Shape[2] != frameDepth {
		t.Fatalf("a frame stands out, a photo without one is a canvas, a cut-out has nothing behind it: %+v", pics)
	}
	out := t.TempDir()
	if _, err := sp.CopySource(out, false); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(out, "pictures", "photo.jpg")); err == nil {
		t.Error("the photo is served beside the scene that holds it")
	}
}

func TestAFrameFitsItsPicture(t *testing.T) {
	for _, c := range []struct{ w, h, wide, tall int }{{300, 200, 32, 22}, {200, 300, 22, 32}, {500, 500, 32, 32}, {2000, 20, 32, 2}} {
		p, err := newPicture("p", &pictureFile{w: c.w, h: c.h}, 2, "#ffffff")
		if err != nil {
			t.Fatal(err)
		}
		border := 2
		if s := p.grid.Shape; s[0] != c.wide+2*border || s[1] != c.tall+2*border {
			t.Errorf("%d x %d: a frame of %v cubes", c.w, c.h, s)
		}
		if p.lo[0] != -p.hi[0] || p.grid.Lo[0] != p.lo[0]-float64(border)*frameVoxel {
			t.Errorf("%d x %d: not in the middle of its frame", c.w, c.h)
		}
		// What shows has the opening's shape: cut, never stretched.
		shown := (p.uv[2] - p.uv[0]) * float64(c.w) / ((p.uv[3] - p.uv[1]) * float64(c.h))
		if want := float64(c.wide) / float64(c.tall); shown < want*0.999 || shown > want*1.001 {
			t.Errorf("%d x %d: shows %.3f in an opening of %.3f", c.w, c.h, shown, want)
		}
	}
}

func TestPicturesThatCannotHang(t *testing.T) {
	ok := map[string][]byte{"p.png": pngOf(t, 8, 8, color.White), "big.png": pngOf(t, 2049, 1, color.White),
		"text.png": []byte("not a picture"), "cut.png": pngOf(t, 64, 64, color.White)[:60]}
	entry := func(rest string) string { return `[{"name": "p", "position": [0, 1, 0], ` + rest + `}]` }
	for _, c := range []struct{ pictures, want string }{
		{entry(`"file": "pictures/none.png", "size": 1`), "not found"},
		{entry(`"file": "pictures/text.png", "size": 1`), "not a PNG or JPEG"},
		{entry(`"file": "pictures/cut.png", "size": 1`), "damaged"},
		{entry(`"file": "pictures/big.png", "size": 1`), "over 2048 a side"},
		{entry(`"file": "builtin:nothing", "size": 1`), "no built-in picture"},
		{entry(`"file": "../p.png", "size": 1`), "pictures folder"},
		{entry(`"file": "pictures/p.png", "size": 40`), "longer side"},
		{entry(`"file": "pictures/p.png", "size": 1, "frame": "red"`), "#rrggbb"},
		{entry(`"file": "pictures/p.png", "size": 1, "glow": 1`), "unknown key"},
		{`[` + strings.Repeat(`{}, `, 32) + `{}]`, "at most 32"},
	} {
		if _, err := Build(pictureSpace(t, c.pictures, ok)); err == nil || !strings.Contains(err.Error(), c.want) {
			t.Errorf("%s: %v, want %q", c.pictures, err, c.want)
		}
	}
}
