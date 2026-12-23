// Package creator lets people the host names make, test and publish voxel
// spaces on this wsd (docs/hosting.md "Letting people make spaces"). The app
// uploads a voxel space source by hash, wsd builds it into a private draft at
// /<path>~draft, and Publish makes that build a new revision served at
// /<path>. Owners can roll back, delete and restore any creator space from the
// admin page's Spaces tab or `wsd creator`.
//
// Who may do what: owners everything; creators ([roles] creator, or an
// invite) make up to spaces_per_creator spaces under [creator] prefix and
// publish, roll back and delete their own; a space's editors edit, test and
// publish that space only.
package creator

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/ratelimit"
	"github.com/josephlee222/webspace/server/internal/textclean"
)

// Limits on what people send.
const (
	MaxTitle    = 64
	MaxEditors  = 16
	MaxPathSegs = 3
	MaxInvites  = 256
	MaxGrants   = 4096
	// AdminActor is who the admin page acts as in records.
	AdminActor = "admin"
)

// Errors with a fixed meaning for the API: each maps to one HTTP status.
var (
	ErrNotFound  = errors.New("no such space")
	ErrForbidden = errors.New("not allowed")
	ErrConflict  = errors.New("conflict")
	ErrBusy      = errors.New("busy")
	ErrLimit     = errors.New("limit reached")
)

// Error is a refusal with words for the person and the kind above.
type Error struct {
	Kind error
	Msg  string
}

func (e *Error) Error() string { return e.Msg }
func (e *Error) Unwrap() error { return e.Kind }

func refuse(kind error, format string, a ...any) error {
	return &Error{Kind: kind, Msg: fmt.Sprintf(format, a...)}
}

// Actor is who asks: a key from a creator session, or the admin page.
type Actor struct {
	Key   string
	Admin bool
}

// Name is the actor as written in records.
func (a Actor) Name() string {
	if a.Admin {
		return AdminActor
	}
	return a.Key
}

// Config wires the service to the rest of wsd.
type Config struct {
	Log      *slog.Logger
	Settings config.Creator
	// Builder builds drafts; nil: InProcess.
	Builder Builder
	// Owner reports whether a key is an owner (wsd.toml or granted).
	Owner func(key string) bool
	// Creators lists wsd.toml's [roles] creator (it reloads with the file).
	Creators func() []string
	// Taken reports addresses in use by spaces outside the creator store,
	// redirects and wsd itself.
	Taken func(path string) bool
	// Changed reloads the site after a change to what is served.
	Changed func()
	// SpaceUpdated tells the rooms of a space that it changed (the app's
	// Reload card).
	SpaceUpdated func(path string)
	// StandIns puts n stand-in players in the rooms of a draft (Try a round);
	// nil: this server has none.
	StandIns func(path string, n int)
	// SavedCheck says what a build's rules do to a space's saved data.
	SavedCheck func(space, dir string) ([]string, error)
	// Muted reports whether a key's chat is muted in a space: it can't ask to
	// remix that space either.
	Muted func(path, key string) bool
	// Sessions issues and checks creator tokens.
	Sessions *auth.Service
	// Banned refuses keys.
	Banned     func(key string) bool
	TrustProxy bool
	Now        func() time.Time
}

// Service is the creator store with its rules. Safe for concurrent use.
type Service struct {
	cfg   Config
	store Store

	mu       sync.Mutex
	pending  map[string]map[string]bool // space id -> SHA-256 the last manifest still needs
	building map[string]bool
	served   map[string]string // path -> what is served there, for SpaceUpdated
	notify   []string          // paths whose rooms hear SpaceUpdated after the next reload

	worker     chan struct{} // one build at a time
	builds     *ratelimit.Buckets
	challenges *ratelimit.Buckets
	asks       *ratelimit.Buckets // requests to remix, by key
	copies     *ratelimit.Buckets // sources taken for a remix, by key
	nonces     nonces
}

// New makes the service over the [creator] folder.
func New(cfg Config) (*Service, error) {
	if cfg.Log == nil {
		cfg.Log = slog.New(slog.DiscardHandler)
	}
	if cfg.Builder == nil {
		cfg.Builder = InProcess
	}
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	for _, f := range []*func(){&cfg.Changed} {
		if *f == nil {
			*f = func() {}
		}
	}
	if cfg.Owner == nil {
		cfg.Owner = func(string) bool { return false }
	}
	if cfg.Creators == nil {
		cfg.Creators = func() []string { return nil }
	}
	if cfg.Taken == nil {
		cfg.Taken = func(string) bool { return false }
	}
	if cfg.Muted == nil {
		cfg.Muted = func(string, string) bool { return false }
	}
	if err := os.MkdirAll(filepath.Join(cfg.Settings.Dir, spacesDir), 0o755); err != nil {
		return nil, fmt.Errorf("creator dir: %w", err)
	}
	return &Service{
		cfg: cfg, store: Store{Dir: cfg.Settings.Dir},
		pending: map[string]map[string]bool{}, building: map[string]bool{},
		worker:     make(chan struct{}, 1),
		builds:     ratelimit.NewBucketsPerHour(cfg.Settings.BuildsPerHour, max(1, cfg.Settings.BuildsPerHour/4)),
		challenges: ratelimit.NewBuckets(10, 10),
		asks:       ratelimit.NewBucketsPerHour(asksPerHour, asksPerHour/2),
		copies:     ratelimit.NewBucketsPerHour(copiesPerHour, copiesPerHour/2),
		nonces:     nonces{m: map[string]nonce{}},
	}, nil
}

// Store is the folder the service keeps.
func (s *Service) Store() Store { return s.store }

func (s *Service) maxBytes() int64 { return int64(s.cfg.Settings.SourceMB) << 20 }

// Role is "owner", "creator" or "" for a key.
func (s *Service) Role(key string) string {
	if key == "" {
		return ""
	}
	if s.cfg.Owner(key) {
		return "owner"
	}
	if slices.Contains(s.cfg.Creators(), key) {
		return "creator"
	}
	if c, err := s.store.Creators(); err == nil {
		for _, g := range c.Grants {
			if g.Key == key {
				return "creator"
			}
		}
	}
	return ""
}

func (s *Service) owner(a Actor) bool { return a.Admin || s.cfg.Owner(a.Key) }

// mayEdit: owners, the creator and the space's editors.
func (s *Service) mayEdit(a Actor, m *Meta) bool {
	return s.owner(a) || a.Key != "" && (m.Creator == a.Key || slices.Contains(m.Editors, a.Key))
}

// mayManage: owners and the creator (roll back, delete, editors).
func (s *Service) mayManage(a Actor, m *Meta) bool {
	return s.owner(a) || a.Key != "" && m.Creator == a.Key
}

// MayEdit reports whether key may edit and test the space with this id.
func (s *Service) MayEdit(id, key string) bool {
	m, err := s.store.Meta(id)
	return err == nil && m.Deleted == nil && s.mayEdit(Actor{Key: key}, m)
}

// get reads a space the actor may see (edit): deleted ones only for owners.
func (s *Service) get(a Actor, id string) (*Meta, error) {
	m, err := s.store.Meta(id)
	if err != nil {
		return nil, refuse(ErrNotFound, "no such space")
	}
	if !s.mayEdit(a, m) || m.Deleted != nil && !s.owner(a) {
		return nil, refuse(ErrNotFound, "no such space") // not even whether it exists
	}
	return m, nil
}

var segRe = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,31}$`)

// CheckAddress checks a new creator space's path: lower-case names under
// [creator] prefix, at most MaxPathSegs of them.
func (s *Service) CheckAddress(p string) (string, error) {
	p, err := config.CleanPath(p)
	if err != nil || p == "/" || config.IsReserved(p) {
		return "", refuse(ErrForbidden, "an address is like /garden: lower-case letters, digits and -")
	}
	prefix := s.cfg.Settings.Prefix
	rest := p
	if prefix != "/" {
		if !strings.HasPrefix(p, prefix+"/") {
			return "", refuse(ErrForbidden, "creator spaces live under %s/", prefix)
		}
		rest = strings.TrimPrefix(p, prefix)
	}
	segs := strings.Split(rest[1:], "/")
	if len(segs) > MaxPathSegs {
		return "", refuse(ErrForbidden, "an address has at most %d parts under %s", MaxPathSegs, prefix)
	}
	for _, seg := range segs {
		if !segRe.MatchString(seg) {
			return "", refuse(ErrForbidden, "%q: lower-case letters, digits and -, starting with a letter or digit", seg)
		}
	}
	return p, nil
}

func cleanTitle(t string) (string, error) {
	t = strings.TrimSpace(textclean.Clean(t, false))
	if t == "" || utf8.RuneCountInString(t) > MaxTitle {
		return "", refuse(ErrForbidden, "a title is 1 to %d characters", MaxTitle)
	}
	return t, nil
}

// Create reserves an address for a new space.
func (s *Service) Create(a Actor, path, title string) (*Meta, error) {
	if !a.Admin && s.Role(a.Key) == "" {
		return nil, refuse(ErrForbidden, "only creators can make spaces on this server")
	}
	p, err := s.CheckAddress(path)
	if err != nil {
		return nil, err
	}
	title, err = cleanTitle(title)
	if err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	all := s.store.All()
	mine := 0
	for _, m := range all {
		if m.Path == p {
			return nil, refuse(ErrConflict, "%s is taken", p)
		}
		if m.Creator == a.Key && m.Deleted == nil {
			mine++
		}
	}
	if s.cfg.Taken(p) || s.cfg.Taken(p+DraftSuffix) {
		return nil, refuse(ErrConflict, "%s is taken", p)
	}
	if !s.owner(a) && mine >= s.cfg.Settings.SpacesPerCreator {
		return nil, refuse(ErrLimit, "you have %d spaces, the most this server allows", mine)
	}
	m := &Meta{ID: newID(10), Path: p, Title: title, Editors: []string{}, Created: s.cfg.Now().UTC(), Next: 1,
		Revisions: []Revision{}}
	if !a.Admin {
		m.Creator = a.Key
	}
	if err := s.store.SaveMeta(m); err != nil {
		return nil, err
	}
	s.cfg.Log.Info("creator space made", "path", p, "by", a.Name())
	return m, nil
}

// Space reads a space for the actor.
func (s *Service) Space(a Actor, id string) (*Meta, error) { return s.get(a, id) }

// Mine lists the spaces the actor may edit (owners: every live one).
func (s *Service) Mine(a Actor) []*Meta {
	var out []*Meta
	for _, m := range s.store.All() {
		if m.Deleted == nil && (m.Creator == a.Key || slices.Contains(m.Editors, a.Key) || s.owner(a)) {
			out = append(out, m)
		}
	}
	return out
}

// PutFiles takes an upload manifest. It answers the SHA-256 of the files
// wsd does not have yet; once none are missing, the manifest becomes the
// space's source.
func (s *Service) PutFiles(a Actor, id string, data []byte) (missing []string, src Manifest, err error) {
	m, err := s.get(a, id)
	if err != nil {
		return nil, nil, err
	}
	man, err := ParseManifest(data, s.maxBytes())
	if err != nil {
		return nil, nil, refuse(ErrForbidden, "%v", err)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	want := map[string]bool{}
	for _, f := range man {
		if !want[f.SHA] && !s.store.HasBlob(m.ID, f.SHA) {
			missing = append(missing, f.SHA)
		}
		want[f.SHA] = true
	}
	if len(missing) > 0 {
		need := map[string]bool{}
		for _, sha := range missing {
			need[sha] = true
		}
		s.pending[m.ID] = need
		return missing, nil, nil
	}
	if err := s.commitSource(m.ID, man); err != nil {
		return nil, nil, err
	}
	return []string{}, man, nil
}

// commitSource checks the sizes against the blobs and writes source.json.
func (s *Service) commitSource(id string, man Manifest) error {
	for i, f := range man {
		fi, err := os.Stat(s.store.blobPath(id, f.SHA))
		if err != nil {
			return refuse(ErrConflict, "%s was not uploaded", f.Path)
		}
		man[i].Size = fi.Size()
	}
	if man.Bytes() > s.maxBytes() {
		return refuse(ErrLimit, "the source is bigger than %d MB", s.cfg.Settings.SourceMB)
	}
	delete(s.pending, id)
	return writeJSONFile(filepath.Join(s.store.spaceDir(id), sourceFile), man)
}

// PutBlob stores one file the last manifest asked for.
func (s *Service) PutBlob(a Actor, id, sha string, b []byte) error {
	m, err := s.get(a, id)
	if err != nil {
		return err
	}
	if int64(len(b)) > s.maxBytes() {
		return refuse(ErrLimit, "a file is at most %d MB", s.cfg.Settings.SourceMB)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.pending[m.ID][sha] {
		return refuse(ErrConflict, "send the manifest (PUT files) first; it lists the files wsd needs")
	}
	if err := s.store.PutBlob(m.ID, sha, b); err != nil {
		return refuse(ErrForbidden, "%v", err)
	}
	return nil
}

// PutZip makes a zipped voxel space folder the space's source.
func (s *Service) PutZip(a Actor, id string, data []byte) (Manifest, error) {
	m, err := s.get(a, id)
	if err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	man, err := ReadZip(data, s.maxBytes(), func(sha string, b []byte) error { return s.store.PutBlob(m.ID, sha, b) })
	if err != nil {
		return nil, refuse(ErrForbidden, "%v", err)
	}
	if err := s.commitSource(m.ID, man); err != nil {
		return nil, err
	}
	return man, nil
}

// BuildDraft builds the space's source into its draft and answers the
// report. Builds queue one at a time; ctx ends the wait.
func (s *Service) BuildDraft(ctx context.Context, a Actor, id string) (*Report, error) {
	m, err := s.get(a, id)
	if err != nil {
		return nil, err
	}
	if !s.owner(a) {
		if ok, wait := s.builds.Allow(a.Key); !ok {
			return nil, refuse(ErrLimit, "%d builds an hour at most; try again in %s", s.cfg.Settings.BuildsPerHour,
				wait.Round(time.Minute))
		}
	}
	src, err := s.store.Source(m.ID)
	if err != nil || src == nil {
		return nil, refuse(ErrConflict, "upload the source first")
	}
	s.mu.Lock()
	if s.building[m.ID] {
		s.mu.Unlock()
		return nil, refuse(ErrBusy, "this space is already building")
	}
	s.building[m.ID] = true
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		delete(s.building, m.ID)
		s.mu.Unlock()
	}()
	select {
	case s.worker <- struct{}{}:
	case <-ctx.Done():
		return nil, refuse(ErrBusy, "another build is running; try again")
	}
	defer func() { <-s.worker }()

	dir := s.store.spaceDir(m.ID)
	work, out := filepath.Join(dir, workDir), filepath.Join(dir, draftDir+".new")
	defer os.RemoveAll(work)
	if err := s.store.layOut(m.ID, src, work); err != nil {
		return nil, err
	}
	if err := os.RemoveAll(out); err != nil {
		return nil, err
	}
	rep, err := s.cfg.Builder.Build(ctx, work, out)
	if err != nil {
		os.RemoveAll(out)
		return nil, err
	}
	if rep.OK && s.cfg.SavedCheck != nil {
		notes, err := s.cfg.SavedCheck(m.Path, out)
		if err != nil {
			rep.Problems = append(rep.Problems, "saved data: "+err.Error())
			rep.OK = false
		}
		rep.Saved = notes
	}
	if err := s.keepDraft(m.ID, a, src, out, rep); err != nil {
		return nil, err
	}
	if s.cfg.StandIns != nil {
		s.cfg.StandIns(m.Path+DraftSuffix, 0)
	}
	s.cfg.Log.Info("creator draft built", "path", m.Path, "ok", rep.OK, "seconds", rep.Seconds, "by", a.Name())
	s.cfg.Changed()
	return rep, nil
}

// keepDraft makes a good build the draft (a failed one leaves no draft, so
// nothing stale can be published) and writes its report.
func (s *Service) keepDraft(id string, a Actor, src Manifest, out string, rep *Report) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	dir := s.store.spaceDir(id)
	os.RemoveAll(filepath.Join(dir, draftDir))
	if rep.OK {
		if err := renameDir(out, filepath.Join(dir, draftDir)); err != nil {
			return err
		}
		if err := writeJSONFile(filepath.Join(dir, draftDir+".source.json"), src); err != nil {
			return err
		}
	} else {
		os.RemoveAll(out)
	}
	return writeJSONFile(filepath.Join(dir, draftFile), Draft{At: s.cfg.Now().UTC(), By: a.Name(),
		Source: src.Hash(), Report: rep})
}

// Publish makes the draft the space's new live revision. base is the live
// revision the publisher last saw: if someone published since, it is a
// conflict and nothing changes.
func (s *Service) Publish(a Actor, id string, base int) (*Revision, error) {
	s.mu.Lock()
	m, err := s.get(a, id)
	if err != nil {
		s.mu.Unlock()
		return nil, err
	}
	if base != m.Live {
		s.mu.Unlock()
		return nil, refuse(ErrConflict, "someone published revision %d since you started; build again from it", m.Live)
	}
	dir := s.store.spaceDir(m.ID)
	d, err := s.store.Draft(m.ID)
	if err != nil || d == nil || d.Report == nil || !d.Report.OK {
		s.mu.Unlock()
		return nil, refuse(ErrConflict, "build a draft without problems first")
	}
	if _, err := os.Stat(filepath.Join(dir, draftDir, config.ManifestName)); err != nil {
		s.mu.Unlock()
		return nil, refuse(ErrConflict, "build a draft without problems first")
	}
	n := max(m.Next, 1)
	rd := filepath.Join(dir, revDir)
	if err := os.MkdirAll(rd, 0o755); err != nil {
		s.mu.Unlock()
		return nil, err
	}
	b, err := os.ReadFile(filepath.Join(dir, draftDir+".source.json"))
	if err == nil {
		err = writeFileAtomic(filepath.Join(rd, strconv.Itoa(n)+".json"), b)
	}
	if err == nil {
		// One rename: a visitor gets the old revision or the new one,
		// never half of one.
		err = renameDir(filepath.Join(dir, draftDir), filepath.Join(rd, strconv.Itoa(n)))
	}
	if err != nil {
		s.mu.Unlock()
		return nil, err
	}
	rev := Revision{N: n, At: s.cfg.Now().UTC(), By: a.Name(), Source: d.Source, Bytes: d.Report.Bytes, Title: d.Report.Title}
	m.Revisions = append(m.Revisions, rev)
	m.Live, m.Next = n, n+1
	if d.Report.Title != "" {
		m.Title = d.Report.Title
	}
	s.prune(m)
	err = s.store.SaveMeta(m)
	os.Remove(filepath.Join(dir, draftFile))
	os.Remove(filepath.Join(dir, draftDir+".source.json"))
	if err == nil {
		s.store.collect(m)
	}
	s.mu.Unlock()
	if err != nil {
		return nil, err
	}
	s.cfg.Log.Info("creator space published", "path", m.Path, "revision", n, "by", a.Name())
	s.cfg.Changed()
	return &rev, nil
}

// prune drops the oldest revisions past revisions_kept (never the live one).
func (s *Service) prune(m *Meta) {
	for len(m.Revisions) > s.cfg.Settings.RevisionsKept {
		i := 0
		if m.Revisions[0].N == m.Live {
			i = 1
		}
		m.Revisions = slices.Delete(m.Revisions, i, i+1)
	}
}

// Rollback makes an older revision live again.
func (s *Service) Rollback(a Actor, id string, n int) error {
	s.mu.Lock()
	m, err := s.get(a, id)
	if err == nil && !s.mayManage(a, m) {
		err = refuse(ErrForbidden, "only the space's creator or an owner can roll it back")
	}
	if err == nil && !slices.ContainsFunc(m.Revisions, func(r Revision) bool { return r.N == n }) {
		err = refuse(ErrNotFound, "no revision %d", n)
	}
	if err == nil && m.Live != n {
		m.Live = n
		err = s.store.SaveMeta(m)
	}
	s.mu.Unlock()
	if err != nil {
		return err
	}
	s.cfg.Log.Info("creator space rolled back", "path", m.Path, "revision", n, "by", a.Name())
	s.cfg.Changed()
	return nil
}

// SetEditors replaces a space's editor list.
func (s *Service) SetEditors(a Actor, id string, keys []string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	m, err := s.get(a, id)
	if err != nil {
		return err
	}
	if !s.mayManage(a, m) {
		return refuse(ErrForbidden, "only the space's creator or an owner can choose its editors")
	}
	if len(keys) > MaxEditors {
		return refuse(ErrLimit, "a space has at most %d editors", MaxEditors)
	}
	out := []string{}
	for _, k := range keys {
		if !config.ValidKey(k) {
			return refuse(ErrForbidden, "%q is not a key", trim(k))
		}
		if k != m.Creator && !slices.Contains(out, k) {
			out = append(out, k)
		}
	}
	m.Editors = out
	return s.store.SaveMeta(m)
}

// SetStandIns puts n stand-in players in the space's draft, so its editor can
// try a game alone. A new build takes them out again.
func (s *Service) SetStandIns(a Actor, id string, n int) error {
	s.mu.Lock()
	m, err := s.get(a, id)
	if err == nil && !s.mayEdit(a, m) {
		err = refuse(ErrForbidden, "only the space's editors can try its draft")
	}
	if err == nil {
		if d, derr := s.store.Draft(m.ID); derr != nil || d == nil || d.Report == nil || !d.Report.OK {
			err = refuse(ErrConflict, "build a draft without problems first")
		}
	}
	s.mu.Unlock()
	if err != nil {
		return err
	}
	if n < 0 || n > contract.MaxStandIns {
		return refuse(ErrLimit, "a draft has at most %d stand-in players", contract.MaxStandIns)
	}
	if s.cfg.StandIns == nil {
		return refuse(ErrNotFound, "this server has no stand-in players")
	}
	s.cfg.StandIns(m.Path+DraftSuffix, n)
	return nil
}

// Delete takes a space offline. Its folder stays DeleteKeep, so an owner
// can restore it; then the janitor removes it.
func (s *Service) Delete(a Actor, id string) error {
	s.mu.Lock()
	m, err := s.get(a, id)
	if err == nil && !s.mayManage(a, m) {
		err = refuse(ErrForbidden, "only the space's creator or an owner can delete it")
	}
	if err == nil && m.Deleted == nil {
		now := s.cfg.Now().UTC()
		m.Deleted = &now
		err = s.store.SaveMeta(m)
	}
	s.mu.Unlock()
	if err != nil {
		return err
	}
	s.cfg.Log.Info("creator space deleted", "path", m.Path, "by", a.Name())
	s.cfg.Changed()
	return nil
}

// Restore brings back a deleted space (owners only).
func (s *Service) Restore(a Actor, id string) error {
	if !s.owner(a) {
		return refuse(ErrForbidden, "only owners can restore a space")
	}
	s.mu.Lock()
	m, err := s.get(a, id)
	if err == nil && m.Deleted != nil {
		if s.cfg.Taken(m.Path) {
			err = refuse(ErrConflict, "%s is taken by another space now", m.Path)
		} else {
			m.Deleted = nil
			err = s.store.SaveMeta(m)
		}
	}
	s.mu.Unlock()
	if err != nil {
		return err
	}
	s.cfg.Changed()
	return nil
}

// Purge removes spaces deleted more than DeleteKeep ago and leftovers of
// stopped builds. wsd runs it at start and every hour.
func (s *Service) Purge() {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.cfg.Now()
	for _, m := range s.store.All() {
		dir := s.store.spaceDir(m.ID)
		if m.Deleted != nil && now.Sub(*m.Deleted) > DeleteKeep {
			if err := os.RemoveAll(dir); err == nil {
				s.cfg.Log.Info("creator space removed for good", "path", m.Path)
			}
			continue
		}
		if !s.building[m.ID] {
			os.RemoveAll(filepath.Join(dir, workDir))
			os.RemoveAll(filepath.Join(dir, draftDir+".new"))
		}
	}
}

// Janitor runs Purge every hour until ctx ends.
func (s *Service) Janitor(ctx context.Context) {
	s.Purge()
	t := time.NewTicker(time.Hour)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			s.Purge()
		}
	}
}

// IsDraft reports whether path is a creator draft's address.
func (s *Service) IsDraft(path string) bool {
	base, ok := strings.CutSuffix(path, DraftSuffix)
	if !ok {
		return false
	}
	for _, m := range s.store.All() {
		if m.Path == base {
			return true
		}
	}
	return false
}

// Resolved lists what the creator store serves, for site.Extra: each live
// revision at its path, and each draft at <path>~draft for its editors.
func (s *Service) Resolved() []config.Resolved {
	var out []config.Resolved
	served := map[string]string{}
	for _, m := range s.store.All() {
		if m.Deleted != nil {
			continue
		}
		dir := s.store.spaceDir(m.ID)
		if m.Live > 0 {
			root := filepath.Join(dir, revDir, strconv.Itoa(m.Live))
			out = append(out, config.Resolved{Root: root, Space: config.Space{Path: m.Path, Dir: "creator/" + m.ID,
				Auth: config.DefaultAuth, MaxUsers: config.DefaultMaxUsers}})
			served[m.Path] = strconv.Itoa(m.Live)
		}
		if d, err := s.store.Draft(m.ID); err == nil && d != nil && d.Report != nil && d.Report.OK {
			id := m.ID
			p := m.Path + DraftSuffix
			out = append(out, config.Resolved{Root: filepath.Join(dir, draftDir), Space: config.Space{Path: p,
				Dir: "creator/" + id + "/draft", Auth: config.AuthEditors, MaxUsers: config.DefaultMaxUsers, Hidden: true,
				Editors: func(key string) bool { return s.MayEdit(id, key) },
				Gate:    func(r *http.Request) bool { return s.gate(id, r) }}})
			served[p] = d.At.String()
		}
	}
	s.mu.Lock()
	if s.served != nil {
		for p, was := range s.served {
			if served[p] != was {
				s.notify = append(s.notify, p)
			}
		}
	}
	s.served = served
	s.mu.Unlock()
	return out
}

// Stamp implements site.Extra.
func (s *Service) Stamp() string { return s.store.Stamp() }

// Reloaded tells the rooms of every space that changed in the last
// Resolved, once the site serves the new folders.
func (s *Service) Reloaded() {
	s.mu.Lock()
	paths := s.notify
	s.notify = nil
	s.mu.Unlock()
	if s.cfg.SpaceUpdated == nil {
		return
	}
	for _, p := range paths {
		s.cfg.SpaceUpdated(p)
	}
}

// Settings is [creator] as wsd read it.
func (s *Service) Settings() config.Creator { return s.cfg.Settings }

// renameDir renames a folder, trying again for a moment: on Windows a
// download still reading a file inside blocks the rename until it ends.
func renameDir(from, to string) error {
	var err error
	for try := range 5 {
		if err = os.Rename(from, to); err == nil {
			return nil
		}
		time.Sleep(time.Duration(try+1) * 100 * time.Millisecond)
	}
	return err
}
