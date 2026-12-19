package space

import (
	"strings"
	"testing"
)

// NPC avatar and model files (v0.3 M17) are read against the app's avatar
// budget; built-in avatars need no file.
func TestNpcFilesAreChecked(t *testing.T) {
	scene := glbJSON(`{"asset":{"version":"2.0"},"nodes":[{"name":"rock"}]}`)
	rigless := glbJSON(`{"asset":{"version":"2.0"},"nodes":[{"name":"hen"}]}`)
	dir := writeSpace(t, `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"logic":"logic.json"}`, map[string][]byte{
		"s.glb":              scene,
		"models/hen.glb":     rigless,
		"avatars/statue.glb": rigless,
		"logic.json": []byte(`{"format":"webspace-logic/1","npcs":{
			"pip":{"at":[0,0,0],"avatar":"builtin:bo"},
			"hen":{"at":[1,0,1],"model":"models/hen.glb"},
			"statue":{"at":[2,0,2],"avatar":"avatars/statue.glb"},
			"ghost":{"at":[3,0,3],"avatar":"avatars/ghost.vrm"}},
			"nav":{"points":[[0,0,0],[4,0,0]],"links":[[0,1]]}}`),
	})
	rep := mustValidate(t, dir)
	wantProblem(t, rep, `npcs.statue "avatars/statue.glb": the model has no skeleton`)
	wantProblem(t, rep, `npcs.ghost "avatars/ghost.vrm"`)
	for _, p := range rep.Problems {
		if strings.Contains(p, "npcs.pip") || strings.Contains(p, "npcs.hen") {
			t.Errorf("fine: %s", p)
		}
	}
	if !strings.Contains(strings.Join(rep.Notes, "\n"), "nav graph of 2 points") {
		t.Errorf("notes %v", rep.Notes)
	}
}
