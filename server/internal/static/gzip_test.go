package static

import (
	"bytes"
	"compress/gzip"
	"container/list"
	"io"
	"math/rand/v2"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func gzipHandler(t *testing.T, files map[string][]byte) (*Handler, string) {
	t.Helper()
	dir := t.TempDir()
	for rel, body := range files {
		if err := os.WriteFile(filepath.Join(dir, rel), body, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	h, err := New(dir)
	if err != nil {
		t.Fatal(err)
	}
	return h, dir
}

func fetch(h http.Handler, path string, hdr ...string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodGet, path, nil)
	for i := 0; i+1 < len(hdr); i += 2 {
		req.Header.Set(hdr[i], hdr[i+1])
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestBigModelsAreGzippedWhenAsked(t *testing.T) {
	scene := bytes.Repeat([]byte("glTF vertex data compresses well "), 4096)
	noise := make([]byte, 64<<10)
	r := rand.New(rand.NewPCG(1, 2))
	for i := range noise {
		noise[i] = byte(r.Uint32())
	}
	h, dir := gzipHandler(t, map[string][]byte{"scene.glb": scene, "noise.glb": noise, "tiny.json": []byte(`{"a":1}`),
		"pic.png": scene})

	rec := fetch(h, "/scene.glb", "Accept-Encoding", "br, gzip")
	if rec.Code != http.StatusOK || rec.Header().Get("Content-Encoding") != "gzip" {
		t.Fatalf("status %d, encoding %q", rec.Code, rec.Header().Get("Content-Encoding"))
	}
	if rec.Header().Get("Vary") != "Accept-Encoding" || rec.Header().Get("Content-Type") != "model/gltf-binary" {
		t.Errorf("headers %v", rec.Header())
	}
	zr, err := gzip.NewReader(rec.Body)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(zr)
	if !bytes.Equal(body, scene) {
		t.Fatal("the gzipped body is not the file")
	}
	gzTag := rec.Header().Get("ETag")

	plain := fetch(h, "/scene.glb")
	if plain.Header().Get("Content-Encoding") != "" || !bytes.Equal(plain.Body.Bytes(), scene) {
		t.Error("a client that does not ask gets gzip")
	}
	if plain.Header().Get("Vary") != "Accept-Encoding" || plain.Header().Get("ETag") == gzTag {
		t.Errorf("plain and gzipped copies share caches: %v", plain.Header())
	}
	ranged := fetch(h, "/scene.glb", "Accept-Encoding", "gzip", "Range", "bytes=10-19")
	if ranged.Code != http.StatusPartialContent || ranged.Header().Get("Content-Encoding") != "" ||
		ranged.Body.String() != string(scene[10:20]) {
		t.Errorf("a resumed download got %d %q", ranged.Code, ranged.Header().Get("Content-Encoding"))
	}
	if again := fetch(h, "/scene.glb", "Accept-Encoding", "gzip", "If-None-Match", gzTag); again.Code != http.StatusNotModified {
		t.Errorf("revalidating the gzipped copy = %d", again.Code)
	}
	for _, p := range []string{"/noise.glb", "/tiny.json", "/pic.png"} {
		if rec := fetch(h, p, "Accept-Encoding", "gzip"); rec.Header().Get("Content-Encoding") != "" {
			t.Errorf("%s was gzipped (noise, tiny files and pictures gain nothing)", p)
		}
	}
	if rec := fetch(h, "/scene.glb", "Accept-Encoding", "gzip;q=0"); rec.Header().Get("Content-Encoding") != "" {
		t.Error("gzip;q=0 got gzip")
	}

	// A rebuilt file is compressed again, not served from the old copy.
	scene2 := bytes.Repeat([]byte("a new build of the same space "), 4096)
	if err := os.WriteFile(filepath.Join(dir, "scene.glb"), scene2, 0o644); err != nil {
		t.Fatal(err)
	}
	later := time.Now().Add(time.Minute)
	_ = os.Chtimes(filepath.Join(dir, "scene.glb"), later, later)
	zr, err = gzip.NewReader(fetch(h, "/scene.glb", "Accept-Encoding", "gzip").Body)
	if err != nil {
		t.Fatal(err)
	}
	if body, _ := io.ReadAll(zr); !bytes.Equal(body, scene2) {
		t.Error("a rebuilt scene.glb was served from the old gzip copy")
	}
}

func TestGzipCacheKeepsToItsLimit(t *testing.T) {
	c := &gzipCache{byKey: map[gzipKey]*gzipEntry{}, lru: list.New(), limit: 3000}
	body := strings.Repeat("abcdefgh", 4096) // about 100 bytes gzipped
	open := func() (io.ReadCloser, error) { return io.NopCloser(strings.NewReader(body)), nil }
	for i := range 100 {
		if c.get(gzipKey{name: string(rune('a' + i%26)), size: int64(len(body)), mod: int64(i)}, open) == nil {
			t.Fatal("no gzip copy")
		}
	}
	if c.bytes > c.limit || c.lru.Len() != len(c.byKey) || c.lru.Len() == 0 {
		t.Errorf("cache holds %d bytes in %d entries (%d keys), limit %d", c.bytes, c.lru.Len(), len(c.byKey), c.limit)
	}
	short := func() (io.ReadCloser, error) { return io.NopCloser(strings.NewReader("short")), nil }
	if c.get(gzipKey{name: "changed", size: int64(len(body))}, short) != nil {
		t.Error("a file that changed while it was read was kept")
	}
}

func TestAcceptsGzip(t *testing.T) {
	for ae, want := range map[string]bool{"gzip": true, "br, gzip;q=0.5": true, "GZIP": true, "gzip;q=0": false,
		"identity": false, "": false, "deflate, br": false} {
		if AcceptsGzip(ae) != want {
			t.Errorf("AcceptsGzip(%q) = %v", ae, !want)
		}
	}
}
