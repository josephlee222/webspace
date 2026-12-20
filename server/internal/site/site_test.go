package site

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/base64"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/manifest"
	"github.com/josephlee222/webspace/server/internal/testspace"
)

func newSite(t *testing.T, configFile, dataDir string) *Site {
	t.Helper()
	s, err := New(slog.New(slog.NewTextHandler(io.Discard, nil)), configFile, dataDir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(s.Close)
	return s
}

func get(t *testing.T, h http.Handler, path string, hdr map[string]string) *http.Response {
	t.Helper()
	r := httptest.NewRequest(http.MethodGet, path, nil)
	r.Host = "lan.test:8080"
	for k, v := range hdr {
		r.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w.Result()
}

func body(t *testing.T, res *http.Response) string {
	t.Helper()
	var rd io.Reader = res.Body
	if res.Header.Get("Content-Encoding") == "gzip" {
		z, err := gzip.NewReader(res.Body)
		if err != nil {
			t.Fatal(err)
		}
		rd = z
	}
	b, _ := io.ReadAll(rd)
	return string(b)
}

func TestContentNegotiation(t *testing.T) {
	data := t.TempDir()
	testspace.Space(t, data, "plaza", "Plaza")
	s := newSite(t, "", data)
	accept := map[string]string{"Accept": manifest.MediaType}

	for _, p := range []string{"/plaza", "/plaza/", "/plaza/space.json"} {
		hdr := accept
		if strings.HasSuffix(p, ".json") {
			hdr = nil // the manifest file itself needs no negotiation
		}
		res := get(t, s, p, hdr)
		if res.StatusCode != 200 || res.Header.Get("Content-Type") != manifest.MediaType {
			t.Fatalf("%s: %d %q", p, res.StatusCode, res.Header.Get("Content-Type"))
		}
		if cl := res.Header.Get("Content-Location"); cl != "/plaza/space.json" {
			t.Errorf("%s: Content-Location %q", p, cl)
		}
		var m struct {
			Title string
			Scene struct{ SHA256 string }
		}
		if err := json.Unmarshal([]byte(body(t, res)), &m); err != nil || m.Title != "Plaza" || len(m.Scene.SHA256) != 64 {
			t.Fatalf("%s: manifest %+v %v", p, m, err)
		}
	}

	// A browser gets HTML that links the manifest.
	res := get(t, s, "/plaza", map[string]string{"Accept": "text/html"})
	b := body(t, res)
	if !strings.HasPrefix(res.Header.Get("Content-Type"), "text/html") ||
		!strings.Contains(b, `<link rel="webspace" href="/plaza/space.json">`) ||
		!strings.Contains(b, "webspace://lan.test:8080/plaza") {
		t.Fatalf("page %q\n%s", res.Header.Get("Content-Type"), b)
	}
	if !strings.Contains(res.Header.Get("Vary"), "Accept") {
		t.Error("page must vary on Accept")
	}
}

// The page a shared link opens (Android review U11): an open button with the
// webspace:// link, Open Graph tags with absolute URLs, the app link, and
// manifest text escaped.
func TestSharedLinkPage(t *testing.T) {
	dir := t.TempDir()
	testspace.Write(t, dir, map[string]string{
		"plaza/space.json": `{"format":"webspace/1","title":"Plaza <b>","description":"A sunny square & fountain",` +
			`"thumbnail":"thumb.png","scene":{"url":"scene.glb"}}`,
		"plaza/scene.glb": string(testspace.GLB(`{"asset":{"version":"2.0"}}`)),
		"plaza/thumb.png": "\x89PNG\r\n\x1a\n",
	})
	s := newSite(t, "", dir)
	res := get(t, s, "/plaza", map[string]string{"Accept": "text/html", "X-Forwarded-Proto": "https"})
	b := body(t, res)
	for _, want := range []string{
		`href="webspace://lan.test:8080/plaza"`,
		`<meta property="og:title" content="Plaza &lt;b&gt;">`,
		`<meta property="og:description" content="A sunny square &amp; fountain">`,
		`<meta property="og:image" content="https://lan.test:8080/plaza/thumb.png">`,
		`<meta property="og:url" content="https://lan.test:8080/plaza">`,
		`href="` + config.DefaultAppURL + `"`,
		"Open in 3D Webspace",
	} {
		if !strings.Contains(b, want) {
			t.Errorf("page lacks %s\n%s", want, b)
		}
	}
	if strings.Contains(b, "<b>") {
		t.Error("title must be escaped")
	}
	if !strings.Contains(res.Header.Get("Content-Security-Policy"), "default-src 'none'") {
		t.Error("page needs a strict CSP")
	}
}

func TestConditionalAndGzip(t *testing.T) {
	data := t.TempDir()
	testspace.Space(t, data, "plaza", strings.Repeat("Big title ", 200))
	s := newSite(t, "", data)
	res := get(t, s, "/plaza/space.json", map[string]string{"Accept-Encoding": "gzip"})
	if res.Header.Get("Content-Encoding") != "gzip" {
		t.Fatal("large manifest not gzipped")
	}
	if !strings.Contains(body(t, res), "Big title") {
		t.Fatal("gzip body")
	}
	res2 := get(t, s, "/plaza/space.json", map[string]string{"If-None-Match": res.Header.Get("ETag")})
	if res2.StatusCode != http.StatusNotModified {
		t.Fatalf("revalidation: %d", res2.StatusCode)
	}
	if acceptsGzip("gzip;q=0") || !acceptsGzip("br, gzip;q=0.5") || acceptsGzip("identity") {
		t.Error("acceptsGzip")
	}
}

func TestWellKnownIndex(t *testing.T) {
	data := t.TempDir()
	testspace.Space(t, data, "plaza", "Plaza")
	testspace.Space(t, data, "gallery", "Gallery")
	s := newSite(t, "", data)
	var idx manifest.Index
	if err := json.Unmarshal([]byte(body(t, get(t, s, WellKnownPath, nil))), &idx); err != nil {
		t.Fatal(err)
	}
	if idx.Format != manifest.IndexFormat || len(idx.Spaces) != 2 ||
		idx.Spaces[0] != (manifest.Entry{Path: "/gallery", Manifest: "/gallery/space.json", Title: "Gallery"}) {
		t.Fatalf("index %+v", idx)
	}
}

func TestStaticFilesAndErrors(t *testing.T) {
	data := t.TempDir()
	testspace.Space(t, data, "plaza", "Plaza")
	testspace.Write(t, data, map[string]string{"plaza/.secret": "x", "loose.txt": "x"})
	s := newSite(t, "", data)
	if res := get(t, s, "/plaza/scene.glb", nil); res.StatusCode != 200 || res.Header.Get("Content-Type") != "model/gltf-binary" {
		t.Fatalf("scene: %d %q", res.StatusCode, res.Header.Get("Content-Type"))
	}
	for _, p := range []string{"/plaza/.secret", "/loose.txt", "/nope", "/plaza/../loose.txt", "/plazaX/scene.glb"} {
		if res := get(t, s, p, nil); res.StatusCode != 404 {
			t.Errorf("%s: %d, want 404", p, res.StatusCode)
		}
	}
	r := httptest.NewRequest(http.MethodPost, "/plaza", nil)
	w := httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != http.StatusMethodNotAllowed {
		t.Errorf("POST: %d", w.Code)
	}
}

func TestConfiguredPathsAndRootSpace(t *testing.T) {
	dir := t.TempDir()
	data := filepath.Join(dir, "spaces")
	testspace.Space(t, data, "halls", "Halls")
	testspace.Space(t, data, "home", "Home")
	cfg := filepath.Join(dir, "wsd.toml")
	testspace.Write(t, dir, map[string]string{"wsd.toml": `
data_dir = "spaces"
[[space]]
path = "/museum/east"
dir = "halls"
[[space]]
path = "/"
dir = "home"
`})
	s := newSite(t, cfg, "")
	accept := map[string]string{"Accept": manifest.MediaType}
	if b := body(t, get(t, s, "/museum/east", accept)); !strings.Contains(b, `"Halls"`) {
		t.Errorf("/museum/east: %s", b)
	}
	if b := body(t, get(t, s, "/", accept)); !strings.Contains(b, `"Home"`) {
		t.Errorf("/: %s", b)
	}
	if res := get(t, s, "/museum/east/scene.glb", nil); res.StatusCode != 200 {
		t.Errorf("nested static: %d", res.StatusCode)
	}
	if res := get(t, s, "/scene.glb", nil); res.StatusCode != 200 {
		t.Errorf("root static: %d", res.StatusCode)
	}
}

func TestBrokenManifestIs503NotCrash(t *testing.T) {
	data := t.TempDir()
	testspace.Write(t, data, map[string]string{"bad/space.json": `{"format":"webspace/1"`})
	s := newSite(t, "", data)
	if res := get(t, s, "/bad/space.json", nil); res.StatusCode != http.StatusServiceUnavailable {
		t.Fatalf("%d", res.StatusCode)
	}
	if res := get(t, s, "/bad", nil); res.StatusCode != 200 {
		t.Fatalf("page: %d", res.StatusCode) // the HTML page still renders, titled by path
	}
}

func TestHotReloadPicksUpNewAndRemovedSpaces(t *testing.T) {
	data := t.TempDir()
	testspace.Space(t, data, "plaza", "Plaza")
	s := newSite(t, "", data)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go s.Watch(ctx, 20*time.Millisecond)

	testspace.Space(t, data, "gallery", "Gallery")
	waitFor(t, func() bool { return get(t, s, "/gallery/space.json", nil).StatusCode == 200 })

	if err := os.RemoveAll(filepath.Join(data, "plaza")); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return get(t, s, "/plaza/space.json", nil).StatusCode == 404 })
	if n := len(s.Spaces()); n != 1 {
		t.Errorf("%d spaces after removal", n)
	}
}

func waitFor(t *testing.T, ok func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if ok() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("condition not met within 5 s")
}

func TestRedirectToAnotherServer(t *testing.T) {
	dir := t.TempDir()
	data := filepath.Join(dir, "spaces")
	testspace.Space(t, data, "plaza", "Plaza")
	testspace.Space(t, data, "gallery", "Gallery")
	cfg := filepath.Join(dir, "wsd.toml")
	testspace.Write(t, dir, map[string]string{"wsd.toml": `
data_dir = "spaces"
[[redirect]]
path = "/gallery"
to = "https://b.example:8443/gallery"
`})
	s := newSite(t, cfg, "")
	accept := map[string]string{"Accept": manifest.MediaType}
	for path, want := range map[string]string{
		"/gallery":            "https://b.example:8443/gallery",
		"/gallery/":           "https://b.example:8443/gallery/",
		"/gallery/space.json": "https://b.example:8443/gallery/space.json",
		"/gallery/scene.glb":  "https://b.example:8443/gallery/scene.glb",
	} {
		res := get(t, s, path, accept)
		if res.StatusCode != http.StatusTemporaryRedirect || res.Header.Get("Location") != want {
			t.Errorf("%s: %d -> %q, want 307 -> %q", path, res.StatusCode, res.Header.Get("Location"), want)
		}
	}
	if res := get(t, s, "/galleryx", nil); res.StatusCode != http.StatusNotFound {
		t.Errorf("/galleryx matched the redirect: %d", res.StatusCode)
	}
	if b := body(t, get(t, s, "/plaza", accept)); !strings.Contains(b, `"Plaza"`) {
		t.Errorf("other spaces still served: %s", b)
	}
}

// TestHomeOpensFromTheBareAddress: home = "/plaza" sends "/" there (apps
// and browsers), nothing else; a space served at "/" wins over it.
func TestHomeOpensFromTheBareAddress(t *testing.T) {
	dir := t.TempDir()
	data := filepath.Join(dir, "spaces")
	testspace.Space(t, data, "plaza", "Plaza")
	cfg := filepath.Join(dir, "wsd.toml")
	testspace.Write(t, dir, map[string]string{"wsd.toml": "data_dir = \"spaces\"\nhome = \"/plaza/\"\n"})
	s := newSite(t, cfg, "")
	accept := map[string]string{"Accept": manifest.MediaType}
	res := get(t, s, "/", accept)
	if res.StatusCode != http.StatusTemporaryRedirect || res.Header.Get("Location") != "/plaza" {
		t.Errorf("/ (app): %d -> %q, want 307 -> /plaza", res.StatusCode, res.Header.Get("Location"))
	}
	if res := get(t, s, "/", nil); res.StatusCode != http.StatusOK || !strings.Contains(body(t, res), "Open in app") {
		t.Errorf("/ (browser): %d, want the space list", res.StatusCode)
	}
	if res := get(t, s, "/?from=link", accept); res.Header.Get("Location") != "/plaza?from=link" {
		t.Errorf("query dropped: %q", res.Header.Get("Location"))
	}
	if res := get(t, s, "/nothing", nil); res.StatusCode != http.StatusNotFound {
		t.Errorf("/nothing: %d, want 404 (only the bare address moves)", res.StatusCode)
	}
	if b := body(t, get(t, s, "/plaza", accept)); !strings.Contains(b, `"Plaza"`) {
		t.Errorf("the home space itself: %s", b)
	}

	rooted := t.TempDir()
	testspace.Space(t, rooted, "lobby", "Lobby")
	testspace.Write(t, rooted, map[string]string{"wsd.toml": "data_dir = \".\"\nhome = \"/plaza\"\n[[space]]\npath = \"/\"\ndir = \"lobby\"\n"})
	s = newSite(t, filepath.Join(rooted, "wsd.toml"), "")
	if b := body(t, get(t, s, "/", accept)); !strings.Contains(b, `"Lobby"`) {
		t.Errorf("a space at / wins over home: %s", b)
	}
}

// TestLogicFolderIsNeverServed: rules and quiz answers stay on the server,
// however the path is spelled.
func TestLogicFolderIsNeverServed(t *testing.T) {
	data := t.TempDir()
	testspace.Space(t, data, "plaza", "Plaza")
	dir := filepath.Join(data, "plaza")
	if err := os.MkdirAll(filepath.Join(dir, "logic"), 0o755); err != nil {
		t.Fatal(err)
	}
	for _, f := range []string{"logic/rules.json", "logic.json", "logical.txt"} {
		if err := os.WriteFile(filepath.Join(dir, filepath.FromSlash(f)), []byte(`{"secret":1}`), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	s := newSite(t, "", data)
	for _, p := range []string{"/plaza/logic/rules.json", "/plaza/LOGIC/rules.json", "/plaza/Logic/rules.json",
		"/plaza/./logic/rules.json", "/plaza/x/../logic/rules.json", "/plaza//logic/rules.json",
		"/plaza/logic./rules.json", "/plaza/logic%20/rules.json", "/plaza/logic%2frules.json",
		"/plaza/logic::$INDEX_ALLOCATION/rules.json", "/plaza/logic/", "/plaza/logic"} {
		if res := get(t, s, p, nil); res.StatusCode != http.StatusNotFound {
			t.Errorf("%s: %d, want 404", p, res.StatusCode)
		}
	}
	// Files that only start with "logic" are ordinary space files.
	for _, p := range []string{"/plaza/logic.json", "/plaza/logical.txt"} {
		if res := get(t, s, p, nil); res.StatusCode != http.StatusOK {
			t.Errorf("%s: %d, want 200", p, res.StatusCode)
		}
	}
}

func TestRolesReloadWithTheFile(t *testing.T) {
	k := func(b byte) string { return base64.RawURLEncoding.EncodeToString(bytes.Repeat([]byte{b}, 32)) }
	dir := t.TempDir()
	cfg := filepath.Join(dir, "wsd.toml")
	testspace.Write(t, dir, map[string]string{"wsd.toml": "data_dir = \".\"\n[roles]\nowner = [\"" + k(1) + "\"]\nmoderator = [\"" + k(1) + "\", \"" + k(2) + "\"]\n"})
	s := newSite(t, cfg, "")
	if s.Role(k(1)) != "owner" || s.Role(k(2)) != "moderator" || s.Role(k(3)) != "" {
		t.Fatalf("roles %q %q %q", s.Role(k(1)), s.Role(k(2)), s.Role(k(3)))
	}
	owners, mods := s.Roles()
	if len(owners) != 1 || len(mods) != 1 || mods[0] != k(2) {
		t.Fatalf("lists %v %v", owners, mods)
	}
	testspace.Write(t, dir, map[string]string{"wsd.toml": "data_dir = \".\"\n[roles]\nmoderator = [\"" + k(3) + "\"]\n"})
	if _, err := s.Reload(); err != nil {
		t.Fatal(err)
	}
	if s.Role(k(1)) != "" || s.Role(k(3)) != "moderator" {
		t.Fatalf("after reload %q %q", s.Role(k(1)), s.Role(k(3)))
	}
}

func TestSavesFollowsTheRules(t *testing.T) {
	dir := t.TempDir()
	testspace.Space(t, dir, "plain", "Plain")
	testspace.Space(t, dir, "farm", "Farm")
	testspace.Write(t, dir, map[string]string{
		"farm/space.json":        `{"format":"webspace/1","title":"Farm","scene":{"url":"scene.glb"},"logic":"logic.json"}`,
		"farm/logic.json":        `{"format": "webspace-logic/1"}`,
		"farm/logic/rules.json":  `{"format": "webspace-rules/1", "player_vars": {"coins": 0}, "saved": ["coins"]}`,
		"plain/logic/rules.json": `{"format": "webspace-rules/1", "vars": {"n": 0}}`,
	})
	s := newSite(t, "", dir)
	if !s.Saves("/farm") {
		t.Error("the farm saves coins")
	}
	if s.Saves("/plain") || s.Saves("/nowhere") {
		t.Error("spaces without saved variables do not save")
	}
}

// TestFrontPageListsTheSpaces: a browser at the bare address gets the
// server's spaces (v0.3.1 M19.26), home first, each with an Open in app
// link; apps still get the home redirect; [page] index = false turns it off.
func TestFrontPageListsTheSpaces(t *testing.T) {
	dir := t.TempDir()
	data := filepath.Join(dir, "spaces")
	testspace.Write(t, data, map[string]string{
		"plaza/space.json": `{"format":"webspace/1","title":"Plaza <b>","description":"A sunny square & fountain",` +
			`"thumbnail":"thumb.png","scene":{"url":"scene.glb"}}`,
		"plaza/scene.glb": string(testspace.GLB(`{"asset":{"version":"2.0"}}`)),
		"plaza/thumb.png": "\x89PNG\r\n\x1a\n",
	})
	testspace.Space(t, data, "attic", "Attic")
	testspace.Space(t, data, "vault", "Vault")
	cfg := filepath.Join(dir, "wsd.toml")
	toml := "data_dir = \"spaces\"\nhome = \"/plaza\"\n[[space]]\npath = \"/vault\"\ndir = \"vault\"\nauth = \"password\"\npassword = \"open-sesame-1\"\n"
	testspace.Write(t, dir, map[string]string{"wsd.toml": toml})
	s := newSite(t, cfg, "")
	res := get(t, s, "/", map[string]string{"Accept": "text/html,application/xhtml+xml,*/*;q=0.8"})
	if res.StatusCode != http.StatusOK {
		t.Fatalf("/: %d", res.StatusCode)
	}
	b := body(t, res)
	for _, want := range []string{
		"<title>lan.test:8080 · 3D Webspace</title>",
		`href="webspace://lan.test:8080/plaza"`,
		`href="webspace://lan.test:8080/attic"`,
		`<img src="/plaza/thumb.png"`,
		"Plaza &lt;b&gt;",
		"A sunny square &amp; fountain",
		`<span class="tag">Home</span>`,
		`<span class="tag">Password</span>`,
		`href="` + config.DefaultAppURL + `"`,
	} {
		if !strings.Contains(b, want) {
			t.Errorf("front page lacks %s\n%s", want, b)
		}
	}
	if strings.Contains(b, "<script") || strings.Contains(b, "<b>") {
		t.Error("no scripts, and titles are escaped")
	}
	if strings.Index(b, "/plaza") > strings.Index(b, "/attic") {
		t.Error("the home space comes first")
	}
	if !strings.Contains(res.Header.Get("Content-Security-Policy"), "default-src 'none'") || res.Header.Get("Vary") != "Accept" {
		t.Errorf("headers: %v", res.Header)
	}

	testspace.Write(t, dir, map[string]string{"wsd.toml": toml + "[page]\nindex = false\n"})
	if _, err := s.Reload(); err != nil {
		t.Fatal(err)
	}
	if res := get(t, s, "/", nil); res.StatusCode != http.StatusTemporaryRedirect {
		t.Errorf("index = false: %d, want the home redirect", res.StatusCode)
	}
	testspace.Write(t, dir, map[string]string{"wsd.toml": "data_dir = \"spaces\"\n[page]\nindex = false\n"})
	if _, err := s.Reload(); err != nil {
		t.Fatal(err)
	}
	if res := get(t, s, "/", nil); res.StatusCode != http.StatusNotFound {
		t.Errorf("no index, no home: %d, want 404", res.StatusCode)
	}
}

// TestFrontPageForTheSamples renders the bare address over the repository's
// sample spaces: every one that serves is listed with its app link, and
// one that cannot (samples/city before its scene is generated) is not.
func TestFrontPageForTheSamples(t *testing.T) {
	samples, err := filepath.Abs("../../../samples")
	if err != nil {
		t.Fatal(err)
	}
	entries, err := os.ReadDir(samples)
	if err != nil {
		t.Skip("no samples folder")
	}
	s := newSite(t, "", samples)
	res := get(t, s, "/", nil)
	if res.StatusCode != http.StatusOK {
		t.Fatalf("/: %d", res.StatusCode)
	}
	b := body(t, res)
	listed := 0
	for _, e := range entries {
		if _, err := os.Stat(filepath.Join(samples, e.Name(), config.ManifestName)); err != nil {
			continue
		}
		want := `href="webspace://lan.test:8080/` + e.Name() + `"`
		if c, _ := s.Check("/" + e.Name()); c.Problem != "" {
			if strings.Contains(b, want) {
				t.Errorf("front page lists broken %s (%s)", e.Name(), c.Problem)
			}
			continue
		}
		listed++
		if !strings.Contains(b, want) {
			t.Errorf("front page lacks %s", want)
		}
	}
	// Generated samples (scene.glb is not checked in) serve only once
	// built, so a fresh clone may list none of them.
	if strings.Count(b, "Open in app") != listed {
		t.Errorf("%d samples, %d app links", listed, strings.Count(b, "Open in app"))
	}
}
