// Package manifest serves space manifests: it fills in the sha256 and bytes
// of every scene and chunk file, answers content negotiation on Accept, and
// builds the /.well-known/webspace index.
//
// A filled manifest is cached until space.json or any file it names changes
// (size or modification time), so a request costs a few stat calls and the
// hash of a 500 MB scene is computed once per change, not per request.
package manifest

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"mime"
	"path"
	"strings"
	"sync"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/rootfs"
	"github.com/josephlee222/webspace/server/internal/space"
)

// MediaType is the manifest's content type (spec: URL scheme and resolution).
const MediaType = "application/webspace+json"

// SessionPath is the session API that wsd injects into every manifest as
// "realtime": {"session": SessionPath}. A manifest without it (a plain
// static host) means the space has no multiplayer room.
const SessionPath = "/api/session"

// Manifest is a filled space.json ready to send.
type Manifest struct {
	Body        []byte // JSON
	ETag        string // strong, from the body's hash
	Title       string
	Description string
	Thumbnail   string        // relative to the space folder, "" if none
	Bounds      [2][3]float64 // room box for position quantisation
}

type stamp struct {
	name  string
	size  int64
	mtime time.Time
}

// Source builds and caches the filled manifest of one space folder.
type Source struct {
	root rootfs.Dir

	mu     sync.Mutex
	stamps []stamp
	cached *Manifest
	hashes map[stamp]string // file stamp -> sha256, survives manifest edits
}

// NewSource reads manifests from the space folder root.
func NewSource(root rootfs.Dir) *Source {
	return &Source{root: root, hashes: map[stamp]string{}}
}

// Get returns the filled manifest, rebuilding it when a file changed.
func (s *Source) Get() (*Manifest, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.cached != nil && s.fresh() {
		return s.cached, nil
	}
	m, stamps, err := s.build()
	if err != nil {
		s.cached = nil
		return nil, err
	}
	s.cached, s.stamps = m, stamps
	// Forget hashes of file versions that are no longer referenced.
	live := make(map[stamp]bool, len(stamps))
	for _, st := range stamps {
		live[st] = true
	}
	for st := range s.hashes {
		if !live[st] {
			delete(s.hashes, st)
		}
	}
	return m, nil
}

func (s *Source) fresh() bool {
	for _, st := range s.stamps {
		cur, err := s.stat(st.name)
		if err != nil || cur != st {
			return false
		}
	}
	return true
}

func (s *Source) stat(name string) (stamp, error) {
	fi, err := s.root.Stat(name)
	if err != nil {
		return stamp{}, err
	}
	if !fi.Mode().IsRegular() {
		return stamp{}, fmt.Errorf("%s is not a regular file", name)
	}
	return stamp{name: name, size: fi.Size(), mtime: fi.ModTime()}, nil
}

func (s *Source) build() (*Manifest, []stamp, error) {
	ms, err := s.stat(space.ManifestName)
	if err != nil {
		return nil, nil, err
	}
	if ms.size > contract.MaxManifestBytes {
		return nil, nil, fmt.Errorf("%s is larger than %d bytes", space.ManifestName, contract.MaxManifestBytes)
	}
	raw, err := s.root.ReadFile(space.ManifestName)
	if err != nil {
		return nil, nil, err
	}
	// Keep every field, known or not; rewrite only the asset entries.
	var doc map[string]json.RawMessage
	if err := json.Unmarshal(raw, &doc); err != nil {
		return nil, nil, fmt.Errorf("%s: invalid JSON: %v", space.ManifestName, err)
	}
	var m space.Manifest
	if err := json.Unmarshal(raw, &m); err != nil {
		return nil, nil, fmt.Errorf("%s: %v", space.ManifestName, err)
	}
	if m.Format != space.Format {
		return nil, nil, fmt.Errorf("%s: format is %q, want %q", space.ManifestName, m.Format, space.Format)
	}
	if m.Scene == nil {
		return nil, nil, fmt.Errorf("%s: scene is missing", space.ManifestName)
	}
	stamps := []stamp{ms}
	fill := func(a *space.Asset) error {
		st, sum, err := s.fileHash(a.URL)
		if err != nil {
			return err
		}
		if st.name != "" {
			stamps = append(stamps, st)
			a.Bytes, a.SHA256 = st.size, sum
		}
		return nil
	}
	if m.Scene.Tiered() {
		for _, a := range []*space.Asset{m.Scene.Mobile, m.Scene.Desktop} {
			if a != nil {
				if err := fill(a); err != nil {
					return nil, nil, err
				}
			}
		}
	} else if err := fill(&m.Scene.Asset); err != nil {
		return nil, nil, err
	}
	for i := range m.Chunks {
		if err := fill(&m.Chunks[i].Asset); err != nil {
			return nil, nil, err
		}
	}
	if doc["scene"], err = json.Marshal(m.Scene); err != nil {
		return nil, nil, err
	}
	if len(m.Chunks) > 0 {
		if doc["chunks"], err = json.Marshal(m.Chunks); err != nil {
			return nil, nil, err
		}
	}
	bounds := m.RoomBounds()
	if p := space.CheckBounds(bounds); p != "" {
		return nil, nil, fmt.Errorf("%s: %s", space.ManifestName, p)
	}
	doc["realtime"] = json.RawMessage(`{"session":"` + SessionPath + `"}`)
	body, err := json.MarshalIndent(doc, "", "  ")
	if err != nil {
		return nil, nil, err
	}
	sum := sha256.Sum256(body)
	return &Manifest{Body: body, ETag: `"` + hex.EncodeToString(sum[:16]) + `"`, Title: m.Title,
		Description: m.Description, Thumbnail: m.Thumbnail, Bounds: bounds}, stamps, nil
}

// fileHash hashes a manifest-relative file. Absolute URLs (other origins)
// are left as the author wrote them: the server cannot see those files.
func (s *Source) fileHash(ref string) (stamp, string, error) {
	name, ok := localName(ref)
	if !ok {
		return stamp{}, "", nil
	}
	st, err := s.stat(name)
	if err != nil {
		return stamp{}, "", fmt.Errorf("%s: %w", ref, unwrapPath(err))
	}
	if h, ok := s.hashes[st]; ok {
		return st, h, nil
	}
	f, err := s.root.Open(name)
	if err != nil {
		return stamp{}, "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return stamp{}, "", err
	}
	sum := hex.EncodeToString(h.Sum(nil))
	s.hashes[st] = sum
	return st, sum, nil
}

// localName maps a relative manifest URL to a file name in the space folder.
func localName(ref string) (string, bool) {
	if ref == "" || strings.Contains(ref, "://") || strings.HasPrefix(ref, "/") || strings.HasPrefix(ref, "//") {
		return "", false
	}
	if i := strings.IndexAny(ref, "?#"); i >= 0 {
		ref = ref[:i]
	}
	p := path.Clean(ref)
	if p == "." || p == ".." || strings.HasPrefix(p, "../") || !fs.ValidPath(p) {
		return "", false
	}
	return p, true
}

func unwrapPath(err error) error {
	var pe *fs.PathError
	if errors.As(err, &pe) {
		return pe.Err
	}
	return err
}

// WantsManifest reports whether an Accept header asks for a manifest: it
// lists application/webspace+json with a non-zero q.
func WantsManifest(accept string) bool {
	for _, part := range strings.Split(accept, ",") {
		mt, params, err := mime.ParseMediaType(strings.TrimSpace(part))
		if err != nil || mt != MediaType {
			continue
		}
		if q, ok := params["q"]; ok && strings.Trim(q, "0.") == "" {
			return false // q=0 means "not acceptable"
		}
		return true
	}
	return false
}

// Entry is one space in the /.well-known/webspace index.
type Entry struct {
	Path     string `json:"path"`
	Manifest string `json:"manifest"`
	Title    string `json:"title,omitempty"`
}

// Index is the /.well-known/webspace document: it maps URL paths to
// manifests so a client that lands on a plain web page can find the space.
type Index struct {
	Format string  `json:"format"`
	Spaces []Entry `json:"spaces"`
}

// IndexFormat names the index document's version.
const IndexFormat = "webspace-index/1"

// MarshalIndex encodes the index.
func MarshalIndex(entries []Entry) ([]byte, error) {
	if entries == nil {
		entries = []Entry{}
	}
	var b bytes.Buffer
	enc := json.NewEncoder(&b)
	enc.SetIndent("", "  ")
	err := enc.Encode(Index{Format: IndexFormat, Spaces: entries})
	return b.Bytes(), err
}
