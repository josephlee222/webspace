package gltfstat

import (
	"fmt"
	"testing"
)

// spawnScene: a portal at the origin facing +Z and a spawn on the +Z side,
// spawnZ metres out, turned by spawnRot (none: it looks towards -Z, at the
// portal; [0,1,0,0]: it looks away, so its camera hangs towards the portal).
func spawnScene(spawnZ float64, spawnRot string, extras string) []byte {
	return build(fmt.Sprintf(`{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0,1]}],"nodes":[
		{"name":"door","extensions":{"OMI_link":{"uri":"../x"}}%s},
		{"name":"arrive","translation":[0,0,%g]%s,"extensions":{"OMI_spawn_point":{"title":"Arrive"}}}]}`,
		extras, spawnZ, spawnRot), nil)
}

func TestSpawnCloseInFrontOfAPortalIsFound(t *testing.T) {
	// Facing away from the portal (rotation 180 about Y: looks +Z), 2.5 m
	// out: the camera hangs back 3.5 m, through the portal.
	s := read(t, spawnScene(2.5, `,"rotation":[0,1,0,0]`, ""))
	if len(s.SpawnsInPortals) != 1 || s.SpawnsInPortals[0].Spawn != "arrive" || s.SpawnsInPortals[0].Portal != "door" {
		t.Fatalf("SpawnsInPortals = %+v", s.SpawnsInPortals)
	}
	if g := s.SpawnsInPortals[0].Gap; g < 2.49 || g > 2.51 {
		t.Fatalf("gap %v, want 2.5", g)
	}
}

func TestSpawnFarEnoughOrFacingThePortalIsFine(t *testing.T) {
	for name, glb := range map[string][]byte{
		"4 m out":           spawnScene(4.0, `,"rotation":[0,1,0,0]`, ""),
		"facing the portal": spawnScene(2.5, "", ""), // camera on the far side, away from it
		"beside the portal": build(`{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0,1]}],"nodes":[
			{"name":"door","extensions":{"OMI_link":{"uri":"../x"}}},
			{"name":"arrive","translation":[5,0,2.5],"rotation":[0,1,0,0],"extensions":{"OMI_spawn_point":{"title":"A"}}}]}`, nil),
	} {
		if s := read(t, glb); len(s.SpawnsInPortals) != 0 {
			t.Errorf("%s: SpawnsInPortals = %+v", name, s.SpawnsInPortals)
		}
	}
}

func TestPortalSizeComesFromItsExtras(t *testing.T) {
	// Spawn 2.5 m out but 2 m to the side: outside a default 1.6 m opening,
	// inside a 6 m wide one.
	glb := func(extras string) []byte {
		return build(fmt.Sprintf(`{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0,1]}],"nodes":[
			{"name":"door","extensions":{"OMI_link":{"uri":"../x"}}%s},
			{"name":"arrive","translation":[2,0,2.5],"rotation":[0,1,0,0],"extras":{"ws:spawn":true}}]}`, extras), nil)
	}
	if s := read(t, glb("")); len(s.SpawnsInPortals) != 0 {
		t.Errorf("default size: %+v", s.SpawnsInPortals)
	}
	if s := read(t, glb(`,"extras":{"ws:portal_size":[6,3,0.6]}`)); len(s.SpawnsInPortals) != 1 {
		t.Errorf("6 m portal: %+v", s.SpawnsInPortals)
	}
}
