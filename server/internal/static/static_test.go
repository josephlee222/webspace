package static

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func newTestHandler(t *testing.T) (*Handler, string) {
	t.Helper()
	dir := t.TempDir()
	write := func(rel, body string) {
		p := filepath.Join(dir, filepath.FromSlash(rel))
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write("plaza/space.json", `{"format":"webspace/1"}`)
	write("plaza/scene.glb", "glTF")
	write("plaza/tex/floor.ktx2", "KTX")
	write(".env", "SECRET=1")
	write("plaza/.hidden/x.txt", "no")
	write("plaza/generate.py", "ANSWERS = ['Pacific']")
	write("plaza/voxspace.json", "{}")
	write("plaza/voxels/ground.vox", "VOX ")
	write("plaza/README.md", "# notes")
	write("plaza/__pycache__/x.cpython-313.pyc", "pyc")
	write("plaza/panes/board.json", "{}")
	h, err := New(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { h.Close() })
	return h, dir
}

func get(h http.Handler, method, target string, hdr map[string]string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, target, nil)
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestServesFilesWithContentTypes(t *testing.T) {
	h, _ := newTestHandler(t)
	cases := []struct{ path, body, ctype string }{
		{"/plaza/space.json", `{"format":"webspace/1"}`, "application/json"},
		{"/plaza/scene.glb", "glTF", "model/gltf-binary"},
		{"/plaza/tex/floor.ktx2", "KTX", "image/ktx2"},
	}
	for _, c := range cases {
		rec := get(h, http.MethodGet, c.path, nil)
		if rec.Code != http.StatusOK {
			t.Fatalf("%s: status %d", c.path, rec.Code)
		}
		if rec.Body.String() != c.body {
			t.Errorf("%s: body %q", c.path, rec.Body.String())
		}
		if got := rec.Header().Get("Content-Type"); got != c.ctype {
			t.Errorf("%s: content-type %q, want %q", c.path, got, c.ctype)
		}
		if rec.Header().Get("ETag") == "" {
			t.Errorf("%s: missing ETag", c.path)
		}
	}
}

func TestNotFoundCases(t *testing.T) {
	h, _ := newTestHandler(t)
	for _, p := range []string{
		"/", "/plaza", "/plaza/", "/missing.glb",
		"/.env", "/plaza/.hidden/x.txt",
		"/../etc/passwd", "/plaza/../../etc/passwd", "/%2e%2e/etc/passwd",
	} {
		if rec := get(h, http.MethodGet, p, nil); rec.Code != http.StatusNotFound {
			t.Errorf("%s: status %d, want 404", p, rec.Code)
		}
	}
}

func TestSymlinkOutsideRootIsRefused(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symlinks need extra privileges on Windows")
	}
	h, dir := newTestHandler(t)
	outside := filepath.Join(t.TempDir(), "secret.txt")
	if err := os.WriteFile(outside, []byte("secret"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(dir, "plaza", "link.txt")); err != nil {
		t.Fatal(err)
	}
	if rec := get(h, http.MethodGet, "/plaza/link.txt", nil); rec.Code != http.StatusNotFound {
		t.Fatalf("symlink escape: status %d, want 404", rec.Code)
	}
}

func TestConditionalAndRangeRequests(t *testing.T) {
	h, _ := newTestHandler(t)
	first := get(h, http.MethodGet, "/plaza/scene.glb", nil)
	etag := first.Header().Get("ETag")

	if rec := get(h, http.MethodGet, "/plaza/scene.glb", map[string]string{"If-None-Match": etag}); rec.Code != http.StatusNotModified {
		t.Errorf("If-None-Match: status %d, want 304", rec.Code)
	}
	rec := get(h, http.MethodGet, "/plaza/scene.glb", map[string]string{"Range": "bytes=1-2"})
	if rec.Code != http.StatusPartialContent || rec.Body.String() != "lT" {
		t.Errorf("Range: status %d body %q", rec.Code, rec.Body.String())
	}
}

func TestRejectsWriteMethods(t *testing.T) {
	h, _ := newTestHandler(t)
	if rec := get(h, http.MethodPost, "/plaza/scene.glb", nil); rec.Code != http.StatusMethodNotAllowed {
		t.Errorf("POST: status %d, want 405", rec.Code)
	}
	if rec := get(h, http.MethodHead, "/plaza/scene.glb", nil); rec.Code != http.StatusOK {
		t.Errorf("HEAD: status %d, want 200", rec.Code)
	}
}

// Author files are never served, however the address spells them; the
// files a space loads next to them are.
func TestAuthorFilesAreNotServed(t *testing.T) {
	h, _ := newTestHandler(t)
	for _, p := range []string{
		"/plaza/generate.py", "/plaza/GENERATE.PY", "/plaza/generate.py.", "/plaza/voxspace.json",
		"/plaza/VoxSpace.JSON", "/plaza/voxels/ground.vox", "/plaza/README.md",
		"/plaza/__pycache__/x.cpython-313.pyc",
	} {
		if rec := get(h, http.MethodGet, p, nil); rec.Code != http.StatusNotFound {
			t.Errorf("GET %s = %d, want 404", p, rec.Code)
		}
	}
	for _, p := range []string{"/plaza/space.json", "/plaza/panes/board.json", "/plaza/scene.glb"} {
		if rec := get(h, http.MethodGet, p, nil); rec.Code != http.StatusOK {
			t.Errorf("GET %s = %d, want 200", p, rec.Code)
		}
	}
}

func TestAuthorFile(t *testing.T) {
	for p, want := range map[string]bool{
		"generate.py": true, "a/b/c.vox": true, "voxspace.json": true, "Notes.MD": true,
		"scene.glb": false, "space.json": false, "panes/answer.json": false, "voxels": false, "python.png": false,
		"blueprints/hut.vox": false, "plaza/Blueprints/HUT.VOX": false, "blueprints/old/hut.vox": true,
		"blueprints.vox": true, "voxels/blueprints/../x.vox": true,
	} {
		if got := AuthorFile(p); got != want {
			t.Errorf("AuthorFile(%q) = %v, want %v", p, got, want)
		}
	}
}
