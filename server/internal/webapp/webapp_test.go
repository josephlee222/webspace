package webapp

import (
	"bytes"
	"io"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"
	"testing/fstest"

	"github.com/andybalholm/brotli"
)

const engine = "the engine, over and over: the engine, the engine, the engine"

// Packed is a small app as `build.py web` packs one.
func packed(t *testing.T, version string) fstest.MapFS {
	t.Helper()
	var z bytes.Buffer
	w := brotli.NewWriter(&z)
	_, _ = io.WriteString(w, engine)
	_ = w.Close()
	return fstest.MapFS{
		PackName: {Data: []byte(`{"version":"` + version + `","config":{"args":[],"executable":"index"},"files":{
			"index.wasm":{"type":"application/wasm","size":61,"sha256":"aa","brotli":true},
			"index.icon.png":{"type":"image/png","size":3,"sha256":"bb","brotli":false}}}`)},
		"index.wasm.br":  {Data: z.Bytes()},
		"index.icon.png": {Data: []byte("png")},
	}
}

func load(t *testing.T, version string) *App {
	t.Helper()
	a, err := Load(packed(t, version))
	if err != nil {
		t.Fatal(err)
	}
	return a
}

func ask(a *App, path, accept string) (*httptest.ResponseRecorder, bool) {
	r := httptest.NewRequest(http.MethodGet, path, nil)
	r.Header.Set("Accept-Encoding", accept)
	w := httptest.NewRecorder()
	ok := a.ServeFile(w, r)
	return w, ok
}

func TestFilesAreCompressedAndKeptForGood(t *testing.T) {
	a := load(t, "1.2.3")
	small, ok := ask(a, a.base()+"index.wasm", "gzip, deflate, br, zstd")
	if !ok || small.Header().Get("Content-Encoding") != "br" || small.Body.Len() >= len(engine) {
		t.Fatalf("not sent compressed: %v, %d bytes", small.Header(), small.Body.Len())
	}
	if b, _ := io.ReadAll(brotli.NewReader(small.Body)); string(b) != engine {
		t.Errorf("unpacks to %q", b)
	}
	plain, _ := ask(a, a.base()+"index.wasm", "gzip")
	if plain.Body.String() != engine || plain.Header().Get("Content-Encoding") != "" || plain.Header().Get("Content-Length") != "61" {
		t.Errorf("without br: %v, %q", plain.Header(), plain.Body)
	}
	for name, want := range map[string]string{
		"Content-Type":                 "application/wasm", // browsers compile it while it arrives only as this
		"Cache-Control":                "public, max-age=31536000, immutable",
		"Vary":                         "Accept-Encoding",
		"Cross-Origin-Embedder-Policy": "require-corp", // a worker's script needs it as much as the page
	} {
		if got := small.Header().Get(name); got != want {
			t.Errorf("%s: %q, want %q", name, got, want)
		}
	}
	if icon, ok := ask(a, a.base()+"index.icon.png", "br"); !ok || icon.Body.String() != "png" || icon.Header().Get("Content-Encoding") != "" {
		t.Errorf("icon: %v, %q", icon.Header(), icon.Body)
	}
	for _, path := range []string{"/_play/plaza", a.base(), a.base() + "nothing.js", a.base() + "pack.json", "/_play/0123456789abcdef/index.wasm"} {
		if _, ok := ask(a, path, "br"); ok {
			t.Errorf("%s is no file of this build", path)
		}
	}
}

// Another version of the app has other addresses, so nobody runs a new page
// with old files from the browser's cache.
func TestAnotherVersionHasOtherAddresses(t *testing.T) {
	if load(t, "1.2.3").base() != load(t, "1.2.3").base() {
		t.Error("the same app has two addresses")
	}
	if load(t, "1.2.3").base() == load(t, "1.2.4").base() {
		t.Error("two versions share an address")
	}
}

func TestPageIsIsolatedAndEscapesTheSpace(t *testing.T) {
	a := load(t, "1.2.3")
	w := httptest.NewRecorder()
	a.ServePage(w, Space{Path: "/plaza</script>", Title: "Plaza <b>", Image: "/plaza/thumb.jpg", Deep: "webspace://h/plaza", AppURL: "https://example.com/app"})
	b := w.Body.String()
	for _, want := range []string{
		"<title>Plaza &lt;b&gt; · 3D Webspace</title>", `<base href="` + a.base() + `">`, `src="/plaza/thumb.jpg"`,
		`href="webspace://h/plaza"`, `"args":[]`, `"play":"/_play"`,
	} {
		if !strings.Contains(b, want) {
			t.Errorf("page lacks %s\n%s", want, b)
		}
	}
	if strings.Contains(b, "plaza</script>") {
		t.Error("the space's path ends the script")
	}
	h := w.Header()
	if h.Get("Cross-Origin-Opener-Policy") != "same-origin" || h.Get("Cross-Origin-Embedder-Policy") != "require-corp" {
		t.Errorf("not isolated, so no threads: %v", h)
	}
	if h.Get("Cache-Control") != "no-cache" {
		t.Error("an updated server must be noticed on the next visit")
	}
	if csp := h.Get("Content-Security-Policy"); !strings.Contains(csp, "script-src 'self' 'unsafe-eval' blob:;") {
		t.Errorf("policy: %s", csp)
	}
	// The page's own scripts and styles are files of the build.
	for _, m := range regexp.MustCompile(`(?:src|href)="(play\.[a-z]+)"`).FindAllStringSubmatch(b, -1) {
		if _, ok := ask(a, a.base()+m[1], "br"); !ok {
			t.Errorf("%s is missing", m[1])
		}
	}
}

func TestNoAppInThisBuild(t *testing.T) {
	if _, err := Load(fstest.MapFS{".gitignore": {}}); err != ErrNone {
		t.Errorf("err = %v", err)
	}
	broken := packed(t, "1.2.3")
	delete(broken, "index.wasm.br")
	if _, err := Load(broken); err == nil || err == ErrNone {
		t.Errorf("a missing file: err = %v", err)
	}
}
