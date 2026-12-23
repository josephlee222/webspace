package creator

import (
	"bytes"
	"encoding/json"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/logic"
)

// templates is where the app keeps what New space starts from.
var templates = filepath.Join("..", "..", "..", "client", "creator", "templates")

// TestEveryTemplatePublishesAndPlays: a space made from each of the app's
// templates, with nothing changed, uploads, builds and publishes, and the
// finished ones then play as testdata/templates says: whole rounds of the
// games, the people to talk to and the buttons of the places.
func TestEveryTemplatePublishesAndPlays(t *testing.T) {
	data, err := os.ReadFile(filepath.Join(templates, "templates.json"))
	if err != nil {
		t.Fatal(err)
	}
	var index struct {
		Templates []struct{ Name, Title, Kind string }
	}
	if err := json.Unmarshal(data, &index); err != nil || len(index.Templates) < 12 {
		t.Fatalf("%d templates, %v", len(index.Templates), err)
	}
	for _, tpl := range index.Templates {
		t.Run(tpl.Name, func(t *testing.T) {
			t.Parallel()
			root := publishTemplate(t, tpl.Name, tpl.Title)
			if tpl.Kind == "blank" {
				return
			}
			play(t, root, filepath.Join("testdata", "templates", tpl.Name+".json"))
		})
	}
}

// publishTemplate makes a space, uploads the template's files as they are and
// publishes them. It returns the folder the server serves.
func publishTemplate(t *testing.T, name, title string) string {
	t.Helper()
	files := map[string][]byte{}
	dir := filepath.Join(templates, name)
	err := filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		rel, err := filepath.Rel(dir, p)
		if err != nil {
			return err
		}
		files[filepath.ToSlash(rel)], err = os.ReadFile(p)
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	h := newHarness(t, nil)
	tok := h.token(h.owner)
	var sp SpaceView
	h.call(tok, "POST", "/spaces", map[string]string{"path": "/" + name, "title": title}, 201, &sp)
	h.upload(tok, sp.ID, files)
	var rep Report
	h.call(tok, "POST", "/spaces/"+sp.ID+"/draft", nil, 200, &rep)
	if !rep.OK || len(rep.Problems) > 0 {
		t.Fatalf("report %+v", rep)
	}
	h.call(tok, "POST", "/spaces/"+sp.ID+"/publish", map[string]int{"base": 0}, 200, nil)
	for _, r := range h.svc.Resolved() {
		if r.Path == "/"+name {
			return r.Root
		}
	}
	t.Fatal("published, but not served")
	return ""
}

// play runs a script of stand-in players against the published space.
func play(t *testing.T, root, script string) {
	t.Helper()
	steps, err := os.ReadFile(script)
	if err != nil {
		t.Fatal(err)
	}
	p, problems := logic.Load(os.DirFS(root), "logic.json")
	if len(problems) > 0 {
		t.Fatal(strings.Join(problems, "\n"))
	}
	var out bytes.Buffer
	code, err := logic.RunScript(p, steps, &out)
	if err != nil || code != 0 || strings.Contains(out.String(), "refused:") {
		t.Fatalf("exit %d, %v\n%s", code, err, out.String())
	}
}
