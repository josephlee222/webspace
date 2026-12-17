package gltfstat

import (
	"bytes"
	"strings"
	"testing"
)

func readAvatar(t *testing.T, glb []byte) *AvatarStats {
	t.Helper()
	a, err := ReadAvatar(bytes.NewReader(glb), int64(len(glb)), DefaultAvatarBudget)
	if err != nil {
		t.Fatal(err)
	}
	return a
}

func measure(a *AvatarStats, key string) int64 {
	for _, m := range a.Measures {
		if m.Key == key {
			return m.Value
		}
	}
	return -1
}

func TestAvatarMeasuresMatchTheApp(t *testing.T) {
	img := pngHeader(1024, 2048)
	glb := build(`{
		"asset":{"version":"2.0"},
		"extensions":{"VRMC_vrm":{},"VRMC_springBone":{"springs":[{"joints":[{"node":1}]},{"joints":[]}]}},
		"nodes":[{"mesh":0},{"name":"hips"},{"name":"spine"},{"mesh":0}],
		"scenes":[{"nodes":[0,3]}],
		"meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1}]}],
		"accessors":[{"count":30},{"count":300}],
		"skins":[{"joints":[1,2]},{"joints":[2]}],
		"materials":[{},{}],
		"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":`+itoa(len(img))+`}],
		"images":[{"bufferView":0,"mimeType":"image/png"}]
	}`, img)
	a := readAvatar(t, glb)
	if a.Format != "vrm1" || !a.Skinned {
		t.Fatalf("format %q skinned %v", a.Format, a.Skinned)
	}
	// The app counts each mesh once (100), not per instance (200).
	want := map[string]int64{"triangles": 100, "textures": 1, "texture_side": 2048, "materials": 2, "bones": 2, "spring_chains": 1}
	for k, v := range want {
		if got := measure(a, k); got != v {
			t.Errorf("%s = %d, want %d", k, got, v)
		}
	}
	if p := a.Problem(); p != "" {
		t.Errorf("problem %q", p)
	}
}

func TestAvatarProblems(t *testing.T) {
	unrigged := build(`{"asset":{"version":"2.0"},"nodes":[{}]}`, nil)
	if p := readAvatar(t, unrigged).Problem(); !strings.Contains(p, "skeleton") {
		t.Errorf("unrigged: %q", p)
	}
	heavy := build(`{"asset":{"version":"2.0"},"nodes":[{}],"skins":[{"joints":[0]}],
		"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],"accessors":[{"count":120000}]}`, nil)
	if p := readAvatar(t, heavy).Problem(); !strings.Contains(p, "triangles is 40000") {
		t.Errorf("heavy: %q", p)
	}
	vrm0 := build(`{"asset":{"version":"2.0"},"nodes":[{}],"skins":[{"joints":[0]}],
		"extensionsRequired":["VRM","EXT_unknown"],
		"extensions":{"VRM":{"secondaryAnimation":{"boneGroups":[{"bones":[0]},{"bones":[0]}]}}}}`, nil)
	a := readAvatar(t, vrm0)
	if a.Format != "vrm0" || measure(a, "spring_chains") != 2 {
		t.Errorf("vrm0: %q %d", a.Format, measure(a, "spring_chains"))
	}
	if len(a.Unsupported) != 1 || a.Unsupported[0] != "EXT_unknown" {
		t.Errorf("unsupported %v", a.Unsupported)
	}
}

func FuzzReadAvatar(f *testing.F) {
	f.Add(build(`{"nodes":[{}],"skins":[{"joints":[0,-1,5]}]}`, nil))
	f.Fuzz(func(t *testing.T, b []byte) {
		_, _ = ReadAvatar(bytes.NewReader(b), int64(len(b)), DefaultAvatarBudget)
	})
}
