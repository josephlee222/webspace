package creator

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base32"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

// The creator folder ([creator] dir):
//
//	creators.json             creators added by invites, and the invites
//	spaces/<id>/meta.json     path, title, creator, editors, revisions, live
//	spaces/<id>/blobs/<sha>   every file of every kept source, by SHA-256
//	spaces/<id>/source.json   the latest upload (a Manifest)
//	spaces/<id>/draft/        the draft build; draft.json its report
//	spaces/<id>/rev/<n>/      published builds; rev/<n>.json their sources
//
// Everything is read from disk on each call (a server has a handful of
// creator spaces), so `wsd creator` on the command line and a running wsd
// see each other's changes. Files are replaced by renaming, so a reader
// never sees half of one.
const (
	creatorsFile = "creators.json"
	spacesDir    = "spaces"
	metaFile     = "meta.json"
	sourceFile   = "source.json"
	draftDir     = "draft"
	draftFile    = "draft.json"
	revDir       = "rev"
	blobsDir     = "blobs"
	workDir      = "work" // the source laid out for a build
	// DeleteKeep is how long a deleted space's folder stays.
	DeleteKeep = 7 * 24 * time.Hour
	// DraftSuffix ends a draft's address: /garden~draft.
	DraftSuffix = "~draft"
)

// Revision is one published build.
type Revision struct {
	N      int       `json:"n"`
	At     time.Time `json:"at"`
	By     string    `json:"by"` // key, or "admin" for the admin page
	Source string    `json:"source"`
	Bytes  int64     `json:"bytes"`
	Title  string    `json:"title,omitempty"`
}

// Meta is a creator space's record.
type Meta struct {
	ID        string     `json:"id"`
	Path      string     `json:"path"`
	Title     string     `json:"title"`
	Creator   string     `json:"creator"` // key; "" when the host made it on the admin page
	Editors   []string   `json:"editors"`
	Created   time.Time  `json:"created"`
	Live      int        `json:"live"` // 0: not published
	Next      int        `json:"next"` // the next revision number
	Revisions []Revision `json:"revisions"`
	Deleted   *time.Time `json:"deleted,omitempty"`
}

// Draft is the last draft build of a space.
type Draft struct {
	At     time.Time `json:"at"`
	By     string    `json:"by"`
	Source string    `json:"source"`
	Report *Report   `json:"report"`
}

// Grant is a creator added by an invite (or `wsd creator add`).
type Grant struct {
	Key    string    `json:"key"`
	At     time.Time `json:"at"`
	Invite string    `json:"invite,omitempty"` // the invite's id
}

// Invite turns its code into the creator role. Only the code's hash is
// kept; the code is shown once, when it is made.
type Invite struct {
	ID      string    `json:"id"`
	Hash    string    `json:"hash"`
	Uses    int       `json:"uses"` // 0: any number
	Used    int       `json:"used"`
	Made    time.Time `json:"made"`
	Expires time.Time `json:"expires"`
	By      string    `json:"by,omitempty"`
}

// Creators is creators.json.
type Creators struct {
	Grants  []Grant  `json:"creators"`
	Invites []Invite `json:"invites"`
}

// Store is the creator folder.
type Store struct {
	Dir string
}

func (s Store) spaceDir(id string) string { return filepath.Join(s.Dir, spacesDir, id) }

// newID is a short random name for a space or an invite.
func newID(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return strings.ToLower(base32.StdEncoding.WithPadding(base32.NoPadding).EncodeToString(b))
}

// validID reports whether id could be one newID made (no path tricks).
func validID(id string) bool {
	if len(id) < 8 || len(id) > 32 {
		return false
	}
	for _, c := range id {
		if !(c >= 'a' && c <= 'z' || c >= '2' && c <= '7') {
			return false
		}
	}
	return true
}

// writeJSON replaces file with v, by writing a temporary file and renaming
// it over (atomic on every OS wsd runs on).
func writeJSONFile(file string, v any) error {
	b, err := json.MarshalIndent(v, "", "  ")
	if err != nil {
		return err
	}
	return writeFileAtomic(file, append(b, '\n'))
}

func writeFileAtomic(file string, b []byte) error {
	if err := os.MkdirAll(filepath.Dir(file), 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(file), ".tmp-*")
	if err != nil {
		return err
	}
	_, werr := tmp.Write(b)
	if cerr := tmp.Close(); werr == nil {
		werr = cerr
	}
	if werr == nil {
		werr = os.Rename(tmp.Name(), file)
	}
	if werr != nil {
		os.Remove(tmp.Name())
	}
	return werr
}

func readJSONFile(file string, v any) error {
	b, err := os.ReadFile(file)
	if err != nil {
		return err
	}
	return json.Unmarshal(b, v)
}

// Meta reads a space's record.
func (s Store) Meta(id string) (*Meta, error) {
	if !validID(id) {
		return nil, os.ErrNotExist
	}
	var m Meta
	if err := readJSONFile(filepath.Join(s.spaceDir(id), metaFile), &m); err != nil {
		return nil, err
	}
	return &m, nil
}

// SaveMeta writes a space's record.
func (s Store) SaveMeta(m *Meta) error {
	return writeJSONFile(filepath.Join(s.spaceDir(m.ID), metaFile), m)
}

// All reads every space's record, sorted by path. A broken record is
// skipped (it names no space anyone can reach).
func (s Store) All() []*Meta {
	ents, _ := os.ReadDir(filepath.Join(s.Dir, spacesDir))
	var out []*Meta
	for _, e := range ents {
		if !e.IsDir() || !validID(e.Name()) {
			continue
		}
		if m, err := s.Meta(e.Name()); err == nil && m.ID == e.Name() {
			out = append(out, m)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Path < out[j].Path })
	return out
}

// Stamp changes when any record or creators.json changes.
func (s Store) Stamp() string {
	var b strings.Builder
	stat := func(f string) {
		if fi, err := os.Stat(f); err == nil {
			fmt.Fprintf(&b, "%d.%d|", fi.Size(), fi.ModTime().UnixNano())
		} else {
			b.WriteString("-|")
		}
	}
	stat(filepath.Join(s.Dir, creatorsFile))
	ents, _ := os.ReadDir(filepath.Join(s.Dir, spacesDir))
	for _, e := range ents {
		if e.IsDir() && validID(e.Name()) {
			b.WriteString(e.Name())
			stat(filepath.Join(s.Dir, spacesDir, e.Name(), metaFile))
			stat(filepath.Join(s.Dir, spacesDir, e.Name(), draftFile))
		}
	}
	return b.String()
}

// Creators reads creators.json (empty when there is none).
func (s Store) Creators() (*Creators, error) {
	var c Creators
	err := readJSONFile(filepath.Join(s.Dir, creatorsFile), &c)
	if errors.Is(err, os.ErrNotExist) {
		return &c, nil
	}
	return &c, err
}

// SaveCreators writes creators.json.
func (s Store) SaveCreators(c *Creators) error {
	return writeJSONFile(filepath.Join(s.Dir, creatorsFile), c)
}

// Source reads a space's latest upload; nil when there is none.
func (s Store) Source(id string) (Manifest, error) {
	var m Manifest
	err := readJSONFile(filepath.Join(s.spaceDir(id), sourceFile), &m)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	return m, err
}

// RevSource reads the source a revision was built from.
func (s Store) RevSource(id string, n int) (Manifest, error) {
	var m Manifest
	err := readJSONFile(filepath.Join(s.spaceDir(id), revDir, strconv.Itoa(n)+".json"), &m)
	return m, err
}

// Draft reads a space's last draft build; nil when there is none.
func (s Store) Draft(id string) (*Draft, error) {
	var d Draft
	err := readJSONFile(filepath.Join(s.spaceDir(id), draftFile), &d)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	return &d, err
}

func (s Store) blobPath(id, sha string) string {
	return filepath.Join(s.spaceDir(id), blobsDir, sha[:2], sha)
}

// HasBlob reports whether a space keeps a file with this SHA-256.
func (s Store) HasBlob(id, sha string) bool {
	_, err := os.Stat(s.blobPath(id, sha))
	return err == nil
}

// PutBlob keeps b under its SHA-256, which must be sha.
func (s Store) PutBlob(id, sha string, b []byte) error {
	sum := sha256.Sum256(b)
	if hex.EncodeToString(sum[:]) != sha {
		return errors.New("the file's SHA-256 does not match its name")
	}
	if s.HasBlob(id, sha) {
		return nil
	}
	return writeFileAtomic(s.blobPath(id, sha), b)
}

// Blob reads a kept file.
func (s Store) Blob(id, sha string) ([]byte, error) {
	if !validSHA(sha) {
		return nil, os.ErrNotExist
	}
	return os.ReadFile(s.blobPath(id, sha))
}

// layOut writes a source's files into dir (emptied first), for a build.
func (s Store) layOut(id string, m Manifest, dir string) error {
	if err := os.RemoveAll(dir); err != nil {
		return err
	}
	for _, f := range m {
		src, err := os.Open(s.blobPath(id, f.SHA))
		if err != nil {
			return fmt.Errorf("%s: %w", f.Path, err)
		}
		dst := filepath.Join(dir, filepath.FromSlash(f.Path))
		err = os.MkdirAll(filepath.Dir(dst), 0o755)
		var out *os.File
		if err == nil {
			out, err = os.OpenFile(dst, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o644)
		}
		if err == nil {
			_, err = io.Copy(out, src)
			if cerr := out.Close(); err == nil {
				err = cerr
			}
		}
		src.Close()
		if err != nil {
			return fmt.Errorf("%s: %w", f.Path, err)
		}
	}
	return nil
}

// collect deletes the blobs no kept source uses, and folders of revisions
// the record no longer lists.
func (s Store) collect(m *Meta) {
	dir := s.spaceDir(m.ID)
	keep := map[string]bool{}
	add := func(man Manifest) {
		for _, f := range man {
			keep[f.SHA] = true
		}
	}
	if src, err := s.Source(m.ID); err == nil {
		add(src)
	} else {
		return // can't tell what is used: keep everything
	}
	if d, err := s.Draft(m.ID); err == nil && d != nil {
		var man Manifest
		if readJSONFile(filepath.Join(dir, draftDir+".source.json"), &man) == nil {
			add(man)
		}
	}
	listed := map[string]bool{}
	for _, r := range m.Revisions {
		listed[strconv.Itoa(r.N)] = true
		man, err := s.RevSource(m.ID, r.N)
		if err != nil {
			return
		}
		add(man)
	}
	ents, _ := os.ReadDir(filepath.Join(dir, revDir))
	for _, e := range ents {
		name := strings.TrimSuffix(e.Name(), ".json")
		if !listed[name] {
			os.RemoveAll(filepath.Join(dir, revDir, e.Name()))
		}
	}
	shards, _ := os.ReadDir(filepath.Join(dir, blobsDir))
	for _, sh := range shards {
		files, _ := os.ReadDir(filepath.Join(dir, blobsDir, sh.Name()))
		for _, f := range files {
			if !keep[f.Name()] {
				os.Remove(filepath.Join(dir, blobsDir, sh.Name(), f.Name()))
			}
		}
	}
}
