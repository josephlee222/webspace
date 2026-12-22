package site

import (
	"net/http"
	"strings"
	"testing"
	"testing/fstest"

	"github.com/josephlee222/webspace/server/internal/testspace"
	"github.com/josephlee222/webspace/server/internal/webapp"
)

const plazaJSON = `{"format":"webspace/1","title":"Plaza","scene":{"url":"scene.glb"},"spawn":"lobby"}`

func webSite(t *testing.T, toml string) (*Site, string) {
	t.Helper()
	dir := t.TempDir()
	testspace.Write(t, dir, map[string]string{
		"wsd.toml":                 "data_dir = \"spaces\"\n" + toml,
		"spaces/plaza/space.json":  plazaJSON,
		"spaces/plaza/scene.glb":   "glTF",
		"spaces/my hut/space.json": plazaJSON,
		"spaces/my hut/scene.glb":  "glTF",
	})
	s := newSite(t, dir+"/wsd.toml", "")
	app, err := webapp.Load(fstest.MapFS{webapp.PackName: {Data: []byte(`{"version":"1.2.3","config":{"args":[]},"files":{}}`)}})
	if err != nil {
		t.Fatal(err)
	}
	s.SetWebApp(app)
	return s, dir
}

var overHTTPS = map[string]string{"Sec-Fetch-Mode": "navigate"}

func TestSpacePageOffersToPlayInTheBrowser(t *testing.T) {
	s, dir := webSite(t, "")
	b := body(t, get(t, s, "/plaza", overHTTPS))
	play, app := strings.Index(b, `href="/_play/plaza"`), strings.Index(b, `href="webspace://`)
	if play < 0 || app < play {
		t.Errorf("Play in this browser comes first, Open in the app second:\n%s", b)
	}
	if front := body(t, get(t, s, "/", overHTTPS)); !strings.Contains(front, `href="/_play/plaza"`) {
		t.Errorf("the front page has no Play:\n%s", front)
	}
	// Browsers give a page on plain http no threads, so it isn't offered.
	if b := body(t, get(t, s, "/plaza", nil)); strings.Contains(b, "/_play") || !strings.Contains(b, "Open in 3D Webspace") {
		t.Errorf("plain http: %s", b)
	}
	if b := body(t, get(t, s, "/plaza", map[string]string{"X-Forwarded-Proto": "https"})); !strings.Contains(b, "/_play/plaza") {
		t.Error("https at the proxy counts")
	}

	res := get(t, s, "/_play/plaza", overHTTPS)
	if b := body(t, res); res.StatusCode != http.StatusOK || !strings.Contains(b, `"space":"/plaza"`) {
		t.Errorf("the app's page: %d\n%s", res.StatusCode, b)
	}

	testspace.Write(t, dir, map[string]string{"wsd.toml": "data_dir = \"spaces\"\n[web]\nenabled = false\n"})
	if _, err := s.Reload(); err != nil {
		t.Fatal(err)
	}
	if b := body(t, get(t, s, "/plaza", overHTTPS)); strings.Contains(b, "/_play") {
		t.Error("[web] enabled = false still offers it")
	}
	if res := get(t, s, "/_play/plaza", overHTTPS); res.StatusCode != http.StatusTemporaryRedirect || res.Header.Get("Location") != "/plaza" {
		t.Errorf("a link to it leads to %d %q, want the space's page", res.StatusCode, res.Header.Get("Location"))
	}
}

func TestPlayPageForWhatIsNotHere(t *testing.T) {
	s, _ := webSite(t, "[[redirect]]\npath = \"/city\"\nto = \"https://city.example/city\"\n")
	for path, want := range map[string]string{
		"/_play":                         "/",
		"/_play/":                        "/",
		"/_play/city":                    "/city",
		"/_play/gone":                    "/gone",
		"/_play/0123456789abcdef/app.js": "/0123456789abcdef/app.js", // an older build's file: 404 there
		"/_play///evil.example/x":        "/evil.example/x",
		"/_play/%5Cevil.example":         "/%5Cevil.example",
	} {
		if res := get(t, s, path, overHTTPS); res.StatusCode != http.StatusTemporaryRedirect || res.Header.Get("Location") != want {
			t.Errorf("%s: %d %q, want %q", path, res.StatusCode, res.Header.Get("Location"), want)
		}
	}
}

// A script can't follow a redirect to another server or see where it leads.
func TestScriptsAreToldWhereASpaceMoved(t *testing.T) {
	s, _ := webSite(t, "[[redirect]]\npath = \"/city\"\nto = \"https://city.example/city\"\n")
	res := get(t, s, "/city", map[string]string{"Sec-Fetch-Mode": "cors", "Accept": "application/webspace+json"})
	if res.StatusCode != http.StatusNoContent || res.Header.Get("Webspace-Location") != "https://city.example/city" {
		t.Errorf("%d %v", res.StatusCode, res.Header)
	}
	if res := get(t, s, "/city", overHTTPS); res.StatusCode != http.StatusTemporaryRedirect {
		t.Errorf("a tab is redirected as ever, got %d", res.StatusCode)
	}
}

func TestLinkPageOpensTheAppWithTheCode(t *testing.T) {
	s, _ := webSite(t, "")
	code := strings.Repeat("aB3-_9xZ", 8)
	r := get(t, s, "/_link/"+code, nil)
	if b := body(t, r); r.StatusCode != http.StatusOK || !strings.Contains(b, `href="webspace://`) || !strings.Contains(b, "/_link/"+code+`"`) {
		t.Errorf("link page: %d %s", r.StatusCode, b)
	}
	for _, bad := range []string{"", "short", code + "/x", code + "%22%3E", strings.Repeat("a", 101)} {
		if r := get(t, s, "/_link/"+bad, nil); r.StatusCode != http.StatusNotFound {
			t.Errorf("/_link/%s: %d, want 404", bad, r.StatusCode)
		}
	}
}
