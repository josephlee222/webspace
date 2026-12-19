package space

import (
	"bytes"
	"strings"
	"testing"
)

func TestPortalStylesAreChecked(t *testing.T) {
	scene := glbJSON(`{"asset":{"version":"2.0"},"nodes":[
		{"name":"ToGallery","extensions":{"OMI_link":{"uri":"../gallery"}},
		 "extras":{"ws:portal_style":{"frame":"arch","surface":"swirl","sound":"portal/loop.ogg","texture":"portal/sky.png"}}},
		{"name":"ToCity","extras":{"ws:portal_style":{"frame":"tunnel","sound":"portal/big.ogg","glow":1}}},
		{"name":"Plain","extras":"not an object"}]}`)
	dir := writeSpace(t, `{"format":"webspace/1","title":"T","scene":{"url":"scenes/s.glb"}}`, map[string][]byte{
		"scenes/s.glb":           scene,
		"scenes/portal/loop.ogg": []byte("OggS"),
		"scenes/portal/sky.png":  []byte("png"),
		"scenes/portal/big.ogg":  bytes.Repeat([]byte("x"), 600<<10),
	})
	rep := mustValidate(t, dir)
	wantProblem(t, rep, `portal "ToCity": style frame "tunnel" is not one of`)
	wantProblem(t, rep, `portal "ToCity": style sound "portal/big.ogg" is 600 KB, at most 512 KB`)
	for _, p := range rep.Problems {
		if strings.Contains(p, "ToGallery") {
			t.Errorf("a good style is fine: %s", p)
		}
	}
	if !strings.Contains(strings.Join(rep.Notes, "\n"), `unknown key "glow"`) {
		t.Errorf("notes %q", rep.Notes)
	}
}

// logic.json portals must name portal nodes of the scene (v0.3 M16).
func TestLogicPortalsNamePortalNodes(t *testing.T) {
	scene := glbJSON(`{"asset":{"version":"2.0"},"nodes":[
		{"name":"farm_gate","extensions":{"OMI_link":{"uri":"../farm"}}},
		{"name":"door","extras":{"ws:link":"#up"}},
		{"name":"rock"}]}`)
	dir := writeSpace(t, `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"logic":"logic.json"}`, map[string][]byte{
		"s.glb": scene,
		"logic.json": []byte(`{"format":"webspace-logic/1","portals":{"farm":{"node":"farm_gate"},"door":{},
			"rock":{},"lost":{"node":"nowhere"}}}`),
	})
	rep := mustValidate(t, dir)
	wantProblem(t, rep, `portals.rock: the scene has no portal node "rock"`)
	wantProblem(t, rep, `portals.lost: the scene has no portal node "nowhere"`)
	for _, p := range rep.Problems {
		if strings.Contains(p, "portals.farm") || strings.Contains(p, "portals.door") {
			t.Errorf("a portal node is fine: %s", p)
		}
	}
}
