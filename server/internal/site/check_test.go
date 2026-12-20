package site

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/manifest"
	"github.com/josephlee222/webspace/server/internal/testspace"
)

// A space whose scene is missing cannot serve: the check says why, and the
// front page and the well-known index leave it out (0.4.0 R.4).
func TestBrokenSpaceIsNotListed(t *testing.T) {
	data := t.TempDir()
	testspace.Space(t, data, "plaza", "Plaza")
	testspace.Space(t, data, "city", "City")
	if err := os.Remove(filepath.Join(data, "city", "scene.glb")); err != nil {
		t.Fatal(err)
	}
	s := newSite(t, "", data)

	c, ok := s.Check("/city")
	if !ok || c.Problem == "" {
		t.Fatalf("city check = %+v %v, want a problem", c, ok)
	}
	if c, _ := s.Check("/plaza"); c.Problem != "" || c.Logic != "" {
		t.Fatalf("plaza check = %+v", c)
	}
	if _, ok := s.Check("/nope"); ok {
		t.Fatal("check of an unknown path")
	}

	var idx manifest.Index
	if err := json.Unmarshal([]byte(body(t, get(t, s, WellKnownPath, nil))), &idx); err != nil {
		t.Fatal(err)
	}
	if len(idx.Spaces) != 1 || idx.Spaces[0].Path != "/plaza" {
		t.Fatalf("index lists %+v", idx.Spaces)
	}
	front := body(t, get(t, s, "/", map[string]string{"Accept": "text/html"}))
	if strings.Contains(front, "/city") || !strings.Contains(front, "/plaza") {
		t.Fatal("front page should list plaza only")
	}
}

// Logic that does not compile leaves the space serving, with the reason;
// working logic reports its min_app.
func TestCheckReportsLogicAndMinApp(t *testing.T) {
	data := t.TempDir()
	testspace.Space(t, data, "farm", "Farm")
	testspace.Space(t, data, "bad", "Bad")
	const sp = `{"format":"webspace/1","title":"T","scene":{"url":"scene.glb"},"logic":"logic.json"}`
	testspace.Write(t, data, map[string]string{
		"farm/space.json":       sp,
		"farm/logic.json":       `{"format": "webspace-logic/1", "min_app": "0.3.1"}`,
		"farm/logic/rules.json": `{"format": "webspace-rules/1", "vars": {"n": 0}}`,
		"bad/space.json":        sp,
		"bad/logic.json":        `{"format": "webspace-logic/1"}`,
		"bad/logic/rules.json":  `{"format": "webspace-rules/1", "vars": {"n": 0}, "rules": [{"on": "nope"}]}`,
	})
	s := newSite(t, "", data)
	if c, _ := s.Check("/farm"); c != (Check{MinApp: "0.3.1"}) {
		t.Fatalf("farm check %+v", c)
	}
	if c, _ := s.Check("/bad"); c.Problem != "" || c.Logic == "" {
		t.Fatalf("bad check %+v, want a logic problem only", c)
	}
}
