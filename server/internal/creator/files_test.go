package creator

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io/fs"
	"strings"
	"testing"
)

func sha(b []byte) string {
	s := sha256.Sum256(b)
	return hex.EncodeToString(s[:])
}

func TestCheckPath(t *testing.T) {
	for _, p := range []string{"voxspace.json", "voxels/ground.vox", "panes/a-b_c.json", "sounds/x.OGG", "logic/rules.json"} {
		if err := CheckPath(p); err != nil {
			t.Errorf("%q refused: %v", p, err)
		}
	}
	for _, p := range []string{"", "/abs.json", "../up.json", "a/../b.json", "a//b.json", ".hidden.json", "a/.git/x.json",
		"run.exe", "script.py", `a\b.json`, "spa ce.json", "ü.json", strings.Repeat("a/", 9) + "x.json",
		strings.Repeat("x", 201) + ".json", "C:/x.json"} {
		if CheckPath(p) == nil {
			t.Errorf("%q accepted", p)
		}
	}
}

func manifestJSON(files ...File) []byte {
	b, _ := json.Marshal(map[string]any{"files": files})
	return b
}

func TestParseManifest(t *testing.T) {
	a, b := sha([]byte("a")), sha([]byte("b"))
	m, err := ParseManifest(manifestJSON(File{"voxels/g.vox", b, 1}, File{"voxspace.json", a, 1}), 100)
	if err != nil || len(m) != 2 || m[0].Path != "voxels/g.vox" {
		t.Fatalf("%v %v", m, err)
	}
	bad := map[string][]byte{
		"no root":     manifestJSON(File{"x.json", a, 1}),
		"case clash":  manifestJSON(File{"voxspace.json", a, 1}, File{"A.json", a, 1}, File{"a.json", a, 1}),
		"bad sha":     manifestJSON(File{"voxspace.json", strings.ToUpper(a), 1}),
		"too big":     manifestJSON(File{"voxspace.json", a, 60}, File{"b.json", b, 60}),
		"negative":    manifestJSON(File{"voxspace.json", a, -1}),
		"file+folder": manifestJSON(File{"voxspace.json", a, 1}, File{"p.json", a, 1}, File{"p.json/x.json", a, 1}),
		"unknown key": []byte(`{"files": [], "x": 1}`),
		"not json":    []byte(`{"files":`),
		"empty":       manifestJSON(),
	}
	for name, data := range bad {
		if _, err := ParseManifest(data, 100); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

type zipEntry struct {
	name string
	body []byte
	mode fs.FileMode
}

func makeZip(t testing.TB, entries ...zipEntry) []byte {
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for _, e := range entries {
		h := &zip.FileHeader{Name: e.name, Method: zip.Deflate}
		if e.mode != 0 {
			h.SetMode(e.mode)
		}
		w, err := zw.CreateHeader(h)
		if err != nil {
			t.Fatal(err)
		}
		w.Write(e.body)
	}
	zw.Close()
	return buf.Bytes()
}

func TestReadZip(t *testing.T) {
	blobs := map[string][]byte{}
	put := func(s string, b []byte) error { blobs[s] = b; return nil }
	z := makeZip(t, zipEntry{"garden/", nil, fs.ModeDir | 0o755}, zipEntry{"garden/voxspace.json", []byte("{}"), 0},
		zipEntry{"garden/voxels/g.vox", []byte("VOX "), 0}, zipEntry{"__MACOSX/garden/._voxspace.json", []byte("x"), 0},
		zipEntry{"garden/.DS_Store", []byte("x"), 0})
	m, err := ReadZip(z, 1<<20, put)
	if err != nil {
		t.Fatal(err)
	}
	if len(m) != 2 || m[0].Path != "voxels/g.vox" || m[1].Path != "voxspace.json" || len(blobs) != 2 {
		t.Fatalf("%+v", m)
	}
	// It writes back as it came (files at the top).
	var out bytes.Buffer
	if err := WriteZip(&out, m, func(s string) ([]byte, error) { return blobs[s], nil }); err != nil {
		t.Fatal(err)
	}
	m2, err := ReadZip(out.Bytes(), 1<<20, put)
	if err != nil || m2.Hash() != m.Hash() {
		t.Fatalf("round trip: %v", err)
	}

	big := bytes.Repeat([]byte{'a'}, 2<<20) // 2 MB of one letter: a few KB zipped
	bad := map[string][]byte{
		"escape":  makeZip(t, zipEntry{"voxspace.json", []byte("{}"), 0}, zipEntry{"../x.json", nil, 0}),
		"symlink": makeZip(t, zipEntry{"voxspace.json", []byte("{}"), 0}, zipEntry{"l.json", []byte("/etc/passwd"), fs.ModeSymlink | 0o777}),
		"bomb":    makeZip(t, zipEntry{"voxspace.json", big, 0}),
		"exe":     makeZip(t, zipEntry{"voxspace.json", []byte("{}"), 0}, zipEntry{"x.exe", nil, 0}),
		"no root": makeZip(t, zipEntry{"a.json", nil, 0}),
		"garbage": []byte("PK not really"),
	}
	for name, data := range bad {
		if _, err := ReadZip(data, 1<<20, put); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func FuzzParseManifest(f *testing.F) {
	a := sha([]byte("a"))
	f.Add(manifestJSON(File{"voxspace.json", a, 1}))
	f.Add(manifestJSON(File{"voxspace.json", a, 1}, File{"voxels/a.vox", a, 9}))
	f.Add([]byte(`{"files":[{"path":"../x","sha256":"","size":1}]}`))
	f.Fuzz(func(t *testing.T, data []byte) {
		m, err := ParseManifest(data, 1<<20)
		if err != nil {
			return
		}
		root := false
		for _, file := range m {
			if CheckPath(file.Path) != nil || !validSHA(file.SHA) || file.Size < 0 {
				t.Fatalf("accepted %+v", file)
			}
			root = root || file.Path == SourceRoot
		}
		if !root || m.Bytes() > 1<<20 {
			t.Fatalf("accepted %+v", m)
		}
	})
}

func FuzzReadZip(f *testing.F) {
	f.Add(makeZip(f, zipEntry{"voxspace.json", []byte("{}"), 0}))
	f.Add(makeZip(f, zipEntry{"g/voxspace.json", []byte("{}"), 0}, zipEntry{"g/voxels/a.vox", []byte("VOX "), 0}))
	f.Add(makeZip(f, zipEntry{"../voxspace.json", []byte("{}"), 0}))
	f.Fuzz(func(t *testing.T, data []byte) {
		var stored int64
		m, err := ReadZip(data, 1<<16, func(s string, b []byte) error {
			if sha(b) != s {
				t.Fatal("blob named by the wrong hash")
			}
			stored += int64(len(b))
			return nil
		})
		if stored > 1<<16+1<<16 {
			t.Fatalf("read %d bytes past the limit", stored)
		}
		if err != nil {
			return
		}
		for _, file := range m {
			if CheckPath(file.Path) != nil {
				t.Fatalf("accepted path %q", file.Path)
			}
		}
		if m.Bytes() > 1<<16 {
			t.Fatal("accepted a source over the limit")
		}
	})
}
