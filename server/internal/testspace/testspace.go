// Package testspace writes small space folders for tests in other packages.
package testspace

import (
	"encoding/binary"
	"os"
	"path/filepath"
	"testing"
)

// GLB returns a minimal valid GLB: a header and a JSON chunk holding js.
func GLB(js string) []byte {
	j := []byte(js)
	for len(j)%4 != 0 {
		j = append(j, ' ')
	}
	b := []byte("glTF")
	b = binary.LittleEndian.AppendUint32(b, 2)
	b = binary.LittleEndian.AppendUint32(b, uint32(20+len(j)))
	b = binary.LittleEndian.AppendUint32(b, uint32(len(j)))
	b = binary.LittleEndian.AppendUint32(b, 0x4E4F534A)
	return append(b, j...)
}

// Write creates files (slash paths) under dir.
func Write(t testing.TB, dir string, files map[string]string) {
	t.Helper()
	for name, data := range files {
		p := filepath.Join(dir, filepath.FromSlash(name))
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(data), 0o644); err != nil {
			t.Fatal(err)
		}
	}
}

// Space writes a space folder named name under dataDir with a scene.glb and
// a manifest titled title.
func Space(t testing.TB, dataDir, name, title string) {
	t.Helper()
	Write(t, dataDir, map[string]string{
		name + "/space.json": `{"format":"webspace/1","title":"` + title + `","scene":{"url":"scene.glb"},"spawn":"lobby","x-extra":{"keep":true}}`,
		name + "/scene.glb":  string(GLB(`{"asset":{"version":"2.0"}}`)),
	})
}
