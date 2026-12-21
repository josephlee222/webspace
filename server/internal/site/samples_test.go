//go:build samples

package site

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

// noFrontPicture lists the samples that need no picture on the front page:
// the new-space template (copied into new spaces, so it carries no
// thumbnail of its own) and the two-server configs.
var noFrontPicture = map[string]bool{"starter": true, "gate": true}

// Every sample a server lists gets a card on the front page with its
// picture, title and a line about it (0.4.0 M25.6: the Build Yard, Neon
// City and Picnic Park joined). Reads samples/, so it carries the
// `samples` build tag (build.py test samples).
func TestSampleFrontPageCards(t *testing.T) {
	root := "../../../samples"
	dirs, err := os.ReadDir(root)
	if err != nil {
		t.Fatal(err)
	}
	seen := map[string]bool{}
	for _, d := range dirs {
		if !d.IsDir() || noFrontPicture[d.Name()] {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(root, d.Name(), "space.json"))
		if err != nil {
			continue // not a space (yet): built samples write space.json
		}
		var m struct{ Title, Description, Thumbnail string }
		if err := json.Unmarshal(raw, &m); err != nil {
			t.Errorf("%s/space.json: %v", d.Name(), err)
			continue
		}
		seen[d.Name()] = true
		if m.Title == "" || m.Description == "" {
			t.Errorf("%s: the front page card needs a title and a description", d.Name())
		}
		if m.Thumbnail == "" {
			t.Errorf("%s: no thumbnail (python tools/build.py shots %s --thumbnails)", d.Name(), d.Name())
			continue
		}
		if _, err := os.Stat(filepath.Join(root, d.Name(), m.Thumbnail)); err != nil {
			t.Errorf("%s: thumbnail %s: %v", d.Name(), m.Thumbnail, err)
		}
	}
	for _, want := range []string{"plaza", "yard", "city", "picnic"} {
		if !seen[want] {
			t.Errorf("samples/%s has no space.json", want)
		}
	}
}
