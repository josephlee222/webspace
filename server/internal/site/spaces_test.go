package site

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/josephlee222/webspace/server/internal/testspace"
)

// GET /api/spaces lists the spaces apps can open, with who is in them;
// hidden and broken spaces stay out, and the admin token never shows up
// anywhere but where asked (0.4.0 R.10).
func TestSpacesList(t *testing.T) {
	dir := t.TempDir()
	data := filepath.Join(dir, "spaces")
	testspace.Space(t, data, "plaza", "Plaza")
	testspace.Space(t, data, "farm", "Farm")
	testspace.Space(t, data, "secret", "Secret")
	testspace.Space(t, data, "city", "City")
	if err := os.Remove(filepath.Join(data, "city", "scene.glb")); err != nil {
		t.Fatal(err)
	}
	testspace.Write(t, dir, map[string]string{"wsd.toml": `
data_dir = "spaces"
home = "/plaza"
[admin]
token = "a-long-enough-admin-token"
[[space]]
path = "/plaza"
dir = "plaza"
[[space]]
path = "/farm"
dir = "farm"
auth = "password"
password = "carrots"
[[space]]
path = "/secret"
dir = "secret"
hidden = true
[[space]]
path = "/city"
dir = "city"
`})
	s := newSite(t, filepath.Join(dir, "wsd.toml"), "")
	if s.AdminToken() != "a-long-enough-admin-token" || !s.HasConfig() {
		t.Fatal("admin token not read")
	}
	res := get(t, s.SpacesHandler(func(p string) int {
		if p == "/farm" {
			return 3
		}
		return 0
	}), SpacesPath, nil)
	var a SpacesAnswer
	if err := json.Unmarshal([]byte(body(t, res)), &a); err != nil {
		t.Fatal(err)
	}
	if len(a.Spaces) != 2 || a.Spaces[0].Path != "/plaza" || !a.Spaces[0].Home || a.Spaces[0].Auth != "open" {
		t.Fatalf("spaces %+v", a.Spaces)
	}
	if f := a.Spaces[1]; f.Path != "/farm" || f.Title != "Farm" || f.Players != 3 || f.Auth != "password" {
		t.Fatalf("farm %+v", f)
	}
	// Hidden spaces still answer at their address.
	if res := get(t, s, "/secret", map[string]string{"Accept": "application/webspace+json"}); res.StatusCode != 200 {
		t.Fatalf("hidden space: %d", res.StatusCode)
	}
}
