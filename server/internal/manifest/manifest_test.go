package manifest

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/testspace"
)

func open(t *testing.T, dir string) *Source {
	t.Helper()
	root, err := os.OpenRoot(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { root.Close() })
	return NewSource(root)
}

func hash(b []byte) string {
	s := sha256.Sum256(b)
	return hex.EncodeToString(s[:])
}

func TestFillsHashesAndKeepsUnknownFields(t *testing.T) {
	dir := t.TempDir()
	scene := testspace.GLB(`{"asset":{"version":"2.0"}}`)
	chunk := testspace.GLB(`{"asset":{"version":"2.0"},"x":1}`)
	testspace.Write(t, dir, map[string]string{
		"space.json": `{"format":"webspace/1","title":"T","scene":{"url":"scene.glb"},
			"chunks":[{"id":"a","url":"c/a.glb","bounds":[[0,0,0],[1,1,1]]},{"id":"cdn","url":"https://cdn.example.com/b.glb","bounds":[[0,0,0],[1,1,1]],"sha256":"ab"}],
			"x-future":{"n":1}}`,
		"scene.glb": string(scene),
		"c/a.glb":   string(chunk),
	})
	m, err := open(t, dir).Get()
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Scene struct {
			URL, SHA256 string
			Bytes       int64
		}
		Chunks []struct {
			ID, SHA256 string
			Bytes      int64
		}
		Future map[string]int `json:"x-future"`
	}
	if err := json.Unmarshal(m.Body, &doc); err != nil {
		t.Fatal(err)
	}
	if doc.Scene.SHA256 != hash(scene) || doc.Scene.Bytes != int64(len(scene)) || doc.Scene.URL != "scene.glb" {
		t.Errorf("scene %+v", doc.Scene)
	}
	if doc.Chunks[0].SHA256 != hash(chunk) || doc.Chunks[0].Bytes != int64(len(chunk)) {
		t.Errorf("chunk %+v", doc.Chunks[0])
	}
	if doc.Chunks[1].SHA256 != "ab" || doc.Chunks[1].Bytes != 0 {
		t.Errorf("remote chunk changed: %+v", doc.Chunks[1])
	}
	if doc.Future["n"] != 1 || m.Title != "T" || !strings.HasPrefix(m.ETag, `"`) {
		t.Errorf("future %v title %q etag %q", doc.Future, m.Title, m.ETag)
	}
}

func TestTieredSceneFilled(t *testing.T) {
	dir := t.TempDir()
	testspace.Write(t, dir, map[string]string{
		"space.json": `{"format":"webspace/1","title":"T","scene":{"mobile":{"url":"m.glb"},"desktop":{"url":"d.glb"}}}`,
		"m.glb":      string(testspace.GLB(`{"m":1}`)),
		"d.glb":      string(testspace.GLB(`{"d":1}`)),
	})
	m, err := open(t, dir).Get()
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(m.Body), `"url": ""`) || strings.Count(string(m.Body), `"sha256"`) != 2 {
		t.Errorf("body %s", m.Body)
	}
}

func TestCachedUntilAFileChanges(t *testing.T) {
	dir := t.TempDir()
	testspace.Space(t, dir, "s", "One")
	src := open(t, filepath.Join(dir, "s"))
	a, _ := src.Get()
	b, _ := src.Get()
	if a != b {
		t.Fatal("second Get rebuilt an unchanged manifest")
	}
	// Change the scene: new hash, new ETag.
	p := filepath.Join(dir, "s", "scene.glb")
	if err := os.WriteFile(p, testspace.GLB(`{"changed":true}`), 0o644); err != nil {
		t.Fatal(err)
	}
	future := time.Now().Add(time.Hour)
	_ = os.Chtimes(p, future, future)
	c, err := src.Get()
	if err != nil {
		t.Fatal(err)
	}
	if c == a || c.ETag == a.ETag {
		t.Fatal("manifest not rebuilt after the scene changed")
	}
}

func TestBuildErrors(t *testing.T) {
	cases := map[string]map[string]string{
		"missing":   {},
		"bad json":  {"space.json": `{`},
		"format":    {"space.json": `{"format":"x","title":"T","scene":{"url":"s.glb"}}`},
		"no scene":  {"space.json": `{"format":"webspace/1","title":"T"}`},
		"no file":   {"space.json": `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"}}`},
		"too large": {"space.json": `{"format":"webspace/1","title":"` + strings.Repeat("x", 300<<10) + `"}`},
	}
	for name, files := range cases {
		dir := t.TempDir()
		testspace.Write(t, dir, files)
		if _, err := open(t, dir).Get(); err == nil {
			t.Errorf("%s: no error", name)
		}
	}
}

func TestEscapingURLsAreNotHashed(t *testing.T) {
	for _, ref := range []string{"../x.glb", "/x.glb", "https://a/x.glb", "//a/x.glb", ""} {
		if _, ok := localName(ref); ok {
			t.Errorf("%q treated as local", ref)
		}
	}
	if n, ok := localName("./a/b.glb?v=1#x"); !ok || n != "a/b.glb" {
		t.Errorf("got %q %v", n, ok)
	}
}

func TestWantsManifest(t *testing.T) {
	yes := []string{"application/webspace+json", "text/html, application/webspace+json;q=0.9", "application/webspace+json; q=1"}
	no := []string{"", "text/html", "*/*", "application/json", "application/webspace+json;q=0", "application/webspace+json;q=0.0"}
	for _, a := range yes {
		if !WantsManifest(a) {
			t.Errorf("%q: want true", a)
		}
	}
	for _, a := range no {
		if WantsManifest(a) {
			t.Errorf("%q: want false", a)
		}
	}
}

func TestIndex(t *testing.T) {
	b, err := MarshalIndex(nil)
	if err != nil || !strings.Contains(string(b), `"spaces": []`) || !strings.Contains(string(b), IndexFormat) {
		t.Errorf("%s %v", b, err)
	}
}
