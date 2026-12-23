package creator

import (
	"fmt"
	"slices"
	"testing"

	"github.com/josephlee222/webspace/server/internal/contract"
)

// TestStandInsOnADraft: an editor puts stand-in players in the draft, within
// the limit; nobody else can, there must be a draft, and a new build starts
// without them.
func TestStandInsOnADraft(t *testing.T) {
	var asked []string
	h := newHarness(t, func(c *Config) {
		c.StandIns = func(path string, n int) { asked = append(asked, fmt.Sprint(path, " ", n)) }
	})
	tok := h.token(h.owner)
	var sp SpaceView
	h.call(tok, "POST", "/spaces", map[string]string{"path": "/garden", "title": "Garden"}, 201, &sp)
	at := "/spaces/" + sp.ID + "/stand_ins"
	h.call(tok, "PUT", at, map[string]int{"count": 2}, 409, nil)

	h.upload(tok, sp.ID, source(t, "sign_board"))
	h.call(tok, "POST", "/spaces/"+sp.ID+"/draft", nil, 200, nil)
	h.call(tok, "PUT", at, map[string]int{"count": 2}, 204, nil)
	h.call(tok, "PUT", at, map[string]int{"count": contract.MaxStandIns + 1}, 429, nil)
	h.call(tok, "PUT", at, map[string]int{"count": -1}, 429, nil)
	h.call(h.token(newKey(t)), "PUT", at, map[string]int{"count": 2}, 404, nil)
	h.call("", "PUT", at, map[string]int{"count": 2}, 401, nil)
	h.call(tok, "POST", "/spaces/"+sp.ID+"/draft", nil, 200, nil)
	want := []string{"/garden~draft 0", "/garden~draft 2", "/garden~draft 0"}
	if !slices.Equal(asked, want) {
		t.Fatalf("asked %q, want %q", asked, want)
	}
}
