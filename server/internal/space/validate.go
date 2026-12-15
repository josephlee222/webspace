// Package space reads and checks space folders (a space.json manifest plus
// the files it points to).
//
// Validate is the M1 stub: it checks the manifest's required fields and that
// the scene file is a well-formed GLB header whose size and hash match the
// manifest. Budget checks (triangles, textures, extensions) come in M2.
package space

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/url"
	"os"
	"path"
	"strings"
)

// Format is the only manifest format this server understands.
const Format = "webspace/1"

// ManifestName is the manifest's file name inside a space folder.
const ManifestName = "space.json"

// MaxManifestBytes is the manifest size cap from the spec.
const MaxManifestBytes = 256 << 10

// Manifest holds the space.json fields the validator reads. Unknown fields
// are allowed so newer manifests still load.
type Manifest struct {
	Format      string `json:"format"`
	Title       string `json:"title"`
	Description string `json:"description,omitempty"`
	Thumbnail   string `json:"thumbnail,omitempty"`
	Scene       *Asset `json:"scene"`
	Spawn       string `json:"spawn,omitempty"`
}

// Asset is a file reference with optional integrity data.
type Asset struct {
	URL    string `json:"url"`
	SHA256 string `json:"sha256,omitempty"`
	Bytes  int64  `json:"bytes,omitempty"`
}

// Report is the outcome of Validate. Problems is empty when the space is valid.
type Report struct {
	Manifest   *Manifest
	SceneBytes int64
	Problems   []string
}

// OK reports whether no problems were found.
func (r *Report) OK() bool { return len(r.Problems) == 0 }

func (r *Report) addf(format string, args ...any) {
	r.Problems = append(r.Problems, fmt.Sprintf(format, args...))
}

// Validate checks the space folder at dir. It returns an error only when the
// folder cannot be opened; everything wrong with the space is in the Report.
// All reads go through os.Root, so a manifest cannot point outside dir.
func Validate(dir string) (*Report, error) {
	root, err := os.OpenRoot(dir)
	if err != nil {
		return nil, err
	}
	defer root.Close()

	rep := &Report{}
	m, err := readManifest(root)
	if err != nil {
		rep.addf("%s: %v", ManifestName, err)
		return rep, nil
	}
	rep.Manifest = m

	if m.Format != Format {
		rep.addf("format is %q, want %q", m.Format, Format)
	}
	if strings.TrimSpace(m.Title) == "" {
		rep.addf("title is missing")
	}
	if m.Scene == nil || m.Scene.URL == "" {
		rep.addf("scene.url is missing")
		return rep, nil
	}
	name, err := localPath(m.Scene.URL)
	if err != nil {
		rep.addf("scene.url %q: %v", m.Scene.URL, err)
		return rep, nil
	}
	checkScene(root, name, m.Scene, rep)
	if m.Thumbnail != "" {
		if tn, err := localPath(m.Thumbnail); err != nil {
			rep.addf("thumbnail %q: %v", m.Thumbnail, err)
		} else if _, err := root.Stat(tn); err != nil {
			rep.addf("thumbnail %q: %v", m.Thumbnail, cleanErr(err))
		}
	}
	return rep, nil
}

func readManifest(root *os.Root) (*Manifest, error) {
	f, err := root.Open(ManifestName)
	if err != nil {
		return nil, cleanErr(err)
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, MaxManifestBytes+1))
	if err != nil {
		return nil, err
	}
	if len(data) > MaxManifestBytes {
		return nil, fmt.Errorf("larger than %d bytes", MaxManifestBytes)
	}
	var m Manifest
	dec := json.NewDecoder(bytes.NewReader(data))
	if err := dec.Decode(&m); err != nil {
		return nil, fmt.Errorf("invalid JSON: %v", err)
	}
	if dec.More() {
		return nil, errors.New("invalid JSON: data after the top-level object")
	}
	return &m, nil
}

// localPath turns a manifest URL into a slash path inside the space folder.
// v1 sample spaces keep their files local; absolute URLs (other origins) are
// checked by the client against assetOrigins, not here.
func localPath(ref string) (string, error) {
	u, err := url.Parse(ref)
	if err != nil {
		return "", err
	}
	if u.Scheme != "" || u.Host != "" {
		return "", errors.New("must be a relative URL for a local check")
	}
	if u.Path == "" || strings.HasPrefix(u.Path, "/") {
		return "", errors.New("must be a relative path")
	}
	p := path.Clean(u.Path)
	if p == ".." || strings.HasPrefix(p, "../") {
		return "", errors.New("points outside the space folder")
	}
	return p, nil
}

// glbHeaderSize is magic + version + length.
const glbHeaderSize = 12

func checkScene(root *os.Root, name string, a *Asset, rep *Report) {
	f, err := root.Open(name)
	if err != nil {
		rep.addf("scene %q: %v", name, cleanErr(err))
		return
	}
	defer f.Close()

	h := sha256.New()
	var hdr [glbHeaderSize]byte
	n, err := io.ReadFull(f, hdr[:])
	h.Write(hdr[:n])
	if err != nil {
		rep.addf("scene %q: too short for a GLB header", name)
		return
	}
	rest, err := io.Copy(h, f)
	if err != nil {
		rep.addf("scene %q: %v", name, err)
		return
	}
	size := int64(n) + rest
	rep.SceneBytes = size

	if string(hdr[0:4]) != "glTF" {
		rep.addf("scene %q: not a GLB file (bad magic)", name)
		return
	}
	if v := binary.LittleEndian.Uint32(hdr[4:8]); v != 2 {
		rep.addf("scene %q: GLB version %d, want 2", name, v)
	}
	if l := int64(binary.LittleEndian.Uint32(hdr[8:12])); l != size {
		rep.addf("scene %q: GLB header says %d bytes, file has %d", name, l, size)
	}
	if a.Bytes != 0 && a.Bytes != size {
		rep.addf("scene.bytes is %d, file has %d", a.Bytes, size)
	}
	if a.SHA256 != "" {
		if got := hex.EncodeToString(h.Sum(nil)); !strings.EqualFold(got, a.SHA256) {
			rep.addf("scene.sha256 does not match the file (file is %s)", got)
		}
	}
}

// cleanErr drops the path from fs errors (it is already in the message).
func cleanErr(err error) error {
	var pe *fs.PathError
	if errors.As(err, &pe) {
		return pe.Err
	}
	return err
}
