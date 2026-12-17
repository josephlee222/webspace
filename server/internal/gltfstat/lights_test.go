package gltfstat

import (
	"bytes"
	"fmt"
	"strings"
	"testing"
)

// litScene is one 2 m mesh at `meshAt` (node "Floor", moved by a parent
// with `parentScale`) and point lights at the given x positions, range 3.
func litScene(meshAt [3]float64, parentScale float64, lightXs []float64, spotCount int) []byte {
	var nodes, defs []string
	nodes = append(nodes, fmt.Sprintf(`{"name":"Group","scale":[%g,%g,%g],"children":[1]}`, parentScale, parentScale, parentScale))
	nodes = append(nodes, fmt.Sprintf(`{"name":"Floor","mesh":0,"translation":[%g,%g,%g]}`, meshAt[0], meshAt[1], meshAt[2]))
	roots := []string{"0"}
	add := func(kind string, x float64) {
		defs = append(defs, fmt.Sprintf(`{"type":%q,"range":3}`, kind))
		nodes = append(nodes, fmt.Sprintf(`{"translation":[%g,1,0],"extensions":{"KHR_lights_punctual":{"light":%d}}}`, x, len(defs)-1))
		roots = append(roots, fmt.Sprint(len(nodes)-1))
	}
	for _, x := range lightXs {
		add("point", x)
	}
	for i := 0; i < spotCount; i++ {
		add("spot", float64(i)*0.1)
	}
	js := `{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[` + strings.Join(roots, ",") + `]}],` +
		`"nodes":[` + strings.Join(nodes, ",") + `],` +
		`"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],` +
		`"accessors":[{"count":3,"componentType":5126,"type":"VEC3","min":[-1,0,-1],"max":[1,0,1]}],` +
		`"extensions":{"KHR_lights_punctual":{"lights":[` + strings.Join(defs, ",") + `]}}}`
	return build(js, nil)
}

func readLit(t *testing.T, glb []byte) *Stats {
	t.Helper()
	s, err := Read(bytes.NewReader(glb), int64(len(glb)))
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func TestEightLightsOnAMeshAreFine(t *testing.T) {
	xs := []float64{0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5, 30, 40} // 8 reach, 2 are far away
	s := readLit(t, litScene([3]float64{}, 1, xs, 8))
	if s.Lights != 18 {
		t.Errorf("Lights = %d, want 18", s.Lights)
	}
	if len(s.LitMeshes) != 0 {
		t.Errorf("LitMeshes = %v, want none", s.LitMeshes)
	}
}

func TestNineLightsOnAMeshAreReported(t *testing.T) {
	xs := []float64{0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5, 3.8}
	s := readLit(t, litScene([3]float64{}, 1, xs, 9))
	if len(s.LitMeshes) != 2 {
		t.Fatalf("LitMeshes = %v, want the point and the spot rows", s.LitMeshes)
	}
	if m := s.LitMeshes[0]; m.Node != "Floor" || m.Kind != "point" || m.Lights != 9 {
		t.Errorf("first row = %+v", m)
	}
}

func TestNodeTransformsMoveTheMesh(t *testing.T) {
	xs := []float64{0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5, 3.8}
	// The parent's scale of 10 puts the floor at x 200: no light reaches it.
	if s := readLit(t, litScene([3]float64{20, 0, 0}, 10, xs, 0)); len(s.LitMeshes) != 0 {
		t.Errorf("LitMeshes = %v, want none for a far mesh", s.LitMeshes)
	}
}
