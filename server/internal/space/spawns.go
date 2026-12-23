package space

import (
	"fmt"
	"os"
	"slices"

	"github.com/josephlee222/webspace/server/internal/gltfstat"
)

// Spawns reads the spawn points of the space folder dir from its scene, by
// name, and says which one people arrive at: the manifest's, else the first
// by name ("" without any).
func Spawns(dir string) (map[string]gltfstat.Spawn, string, error) {
	root, err := os.OpenRoot(dir)
	if err != nil {
		return nil, "", err
	}
	defer root.Close()
	m, err := readManifest(root)
	if err != nil {
		return nil, "", fmt.Errorf("%s: %v", ManifestName, err)
	}
	f, err := root.Open(m.Scene.URL)
	if err != nil {
		return nil, "", err
	}
	defer f.Close()
	fi, err := f.Stat()
	if err != nil {
		return nil, "", err
	}
	st, err := gltfstat.Read(f, fi.Size())
	if err != nil {
		return nil, "", err
	}
	first := m.Spawn
	if _, ok := st.Spawns[first]; !ok {
		first = ""
		names := make([]string, 0, len(st.Spawns))
		for n := range st.Spawns {
			names = append(names, n)
		}
		if len(names) > 0 {
			first = slices.Min(names)
		}
	}
	return st.Spawns, first, nil
}
