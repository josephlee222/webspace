// Package avatars lets people in a room see each other's imported avatars
// (v0.2 M9.8). Each space's own server keeps the files; there is no
// central avatar service.
//
//	PUT  /api/avatars/<sha256>   the avatar file; Authorization: Bearer <room session token>
//	GET  /api/avatars/<sha256>   the file (HEAD: is it here?)
//
// Files are named by their SHA-256, which the uploader sends in its Hello
// as "sha256:<hex>", so the same avatar is stored once however many people
// and spaces use it, and a client never fetches one it already has. An
// upload must hash to its name and fit the app's phone budget (the same
// check the app runs at import). The folder is kept under a quota by
// deleting the least recently used files; uploads are rate limited per
// person and per client address.
//
// Fetching needs no token: a file is only reachable by its hash, which
// only the people in a room learn, and anyone who learns it has already
// seen the avatar. That keeps fetches cacheable by any HTTP cache.
package avatars

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/clientip"
	"github.com/josephlee222/webspace/server/internal/gltfstat"
)

// Path is the endpoint prefix, under wsd's reserved /api. Session answers
// carry it so apps know the server shares avatars.
const Path = "/api/avatars/"

// Ref is the Hello avatar_url prefix of a shared avatar: "sha256:<hex>".
const Ref = "sha256:"

// ContentType is what GET answers with.
const ContentType = "model/gltf-binary"

// touchEvery is how often a file's modification time is moved to "now" when
// it is fetched, so the least-recently-used order survives a restart
// without a write per fetch.
const touchEvery = time.Hour

// Error codes in {"error": code, "message": text} answers.
const (
	CodeBadRequest   = "bad_request"
	CodeUnauthorized = "unauthorized"
	CodeTooLarge     = "too_large"
	CodeHashMismatch = "hash_mismatch"
	CodeNotAvatar    = "not_avatar"
	CodeOverBudget   = "over_budget"
	CodeRateLimited  = "rate_limited"
)

// Verifier checks room session tokens (auth.Service).
type Verifier interface {
	Verify(token string) (auth.Claims, error)
}

// Config for New.
type Config struct {
	Log        *slog.Logger
	Dir        string
	QuotaBytes int64 // disk use; least recently used files are deleted past it
	PerHour    int   // uploads per key and per client address per hour
	TrustProxy bool  // client address from X-Forwarded-For
	Auth       Verifier
	Budget     gltfstat.AvatarBudget // zero value: gltfstat.DefaultAvatarBudget
	// UploadTimeout bounds reading one upload's body, so a stalled or
	// trickling upload cannot hold a socket and a temporary file. Zero
	// means DefaultUploadTimeout.
	UploadTimeout time.Duration
	Now           func() time.Time
}

// DefaultUploadTimeout lets an 8 MB avatar arrive at about 0.5 Mbit/s.
const DefaultUploadTimeout = 2 * time.Minute

type entry struct {
	size    int64
	used    time.Time // last upload or fetch
	touched time.Time // last time the file's mtime was moved
}

// Store keeps the shared avatars. It is safe for concurrent use.
type Store struct {
	cfg   Config
	mu    sync.Mutex
	files map[string]*entry // sha256 hex -> file
	total int64
	seen  map[string][]time.Time // "k:"+key or "a:"+address -> recent uploads
}

// New creates Dir if needed and indexes the files already there (their
// modification time is their last use). Half-written uploads from a crash
// are deleted.
func New(cfg Config) (*Store, error) {
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	if cfg.Log == nil {
		cfg.Log = slog.New(slog.DiscardHandler)
	}
	if cfg.Budget == (gltfstat.AvatarBudget{}) {
		cfg.Budget = gltfstat.DefaultAvatarBudget
	}
	if cfg.UploadTimeout <= 0 {
		cfg.UploadTimeout = DefaultUploadTimeout
	}
	if cfg.Auth == nil {
		return nil, errors.New("avatars: Config.Auth is required")
	}
	if err := os.MkdirAll(cfg.Dir, 0o750); err != nil {
		return nil, err
	}
	s := &Store{cfg: cfg, files: map[string]*entry{}, seen: map[string][]time.Time{}}
	entries, err := os.ReadDir(cfg.Dir)
	if err != nil {
		return nil, err
	}
	for _, e := range entries {
		name := e.Name()
		if e.IsDir() {
			continue
		}
		if strings.HasPrefix(name, ".upload-") {
			_ = os.Remove(filepath.Join(cfg.Dir, name))
			continue
		}
		id, ok := strings.CutSuffix(name, ".glb")
		if !ok || !ValidID(id) {
			continue
		}
		info, err := e.Info()
		if err != nil {
			continue
		}
		s.files[id] = &entry{size: info.Size(), used: info.ModTime(), touched: info.ModTime()}
		s.total += info.Size()
	}
	s.mu.Lock()
	s.evict("")
	s.mu.Unlock()
	return s, nil
}

// ValidID reports whether id is a lowercase hex SHA-256.
func ValidID(id string) bool {
	if len(id) != 64 {
		return false
	}
	for i := 0; i < len(id); i++ {
		c := id[i]
		if (c < '0' || c > '9') && (c < 'a' || c > 'f') {
			return false
		}
	}
	return true
}

// Register adds the endpoints to mux. GET also answers HEAD.
func (s *Store) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET "+Path+"{id}", s.serveGet)
	mux.HandleFunc("PUT "+Path+"{id}", s.servePut)
}

// Has reports whether the avatar id is stored.
func (s *Store) Has(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.files[id] != nil
}

// Usage is the stored files' count and total size.
func (s *Store) Usage() (files int, bytes int64) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.files), s.total
}

func (s *Store) path(id string) string { return filepath.Join(s.cfg.Dir, id+".glb") }

func (s *Store) serveGet(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !ValidID(id) {
		fail(w, http.StatusNotFound, CodeBadRequest, "an avatar is named by its lowercase hex SHA-256")
		return
	}
	s.mu.Lock()
	e := s.files[id]
	touch := false
	if e != nil {
		now := s.cfg.Now()
		e.used = now
		if now.Sub(e.touched) >= touchEvery {
			e.touched, touch = now, true
		}
	}
	s.mu.Unlock()
	if e == nil {
		fail(w, http.StatusNotFound, "not_found", "no such avatar here")
		return
	}
	if touch {
		now := s.cfg.Now()
		_ = os.Chtimes(s.path(id), now, now)
	}
	f, err := os.Open(s.path(id))
	if err != nil {
		s.forget(id) // deleted behind wsd's back
		fail(w, http.StatusNotFound, "not_found", "no such avatar here")
		return
	}
	defer f.Close()
	h := w.Header()
	h.Set("Content-Type", ContentType)
	h.Set("Cache-Control", "public, max-age=31536000, immutable") // the name is the content
	h.Set("ETag", `"`+id+`"`)
	h.Set("X-Content-Type-Options", "nosniff")
	http.ServeContent(w, r, "", time.Time{}, f)
}

func (s *Store) servePut(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if !ValidID(id) {
		fail(w, http.StatusBadRequest, CodeBadRequest, "an avatar is named by its lowercase hex SHA-256")
		return
	}
	token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	claims, err := s.cfg.Auth.Verify(strings.TrimSpace(token))
	if !ok || err != nil {
		fail(w, http.StatusUnauthorized, CodeUnauthorized, "a room session token is needed to share an avatar")
		return
	}
	if s.Has(id) {
		writeJSON(w, http.StatusOK, map[string]string{"id": id})
		return
	}
	if r.ContentLength > s.cfg.Budget.Bytes {
		fail(w, http.StatusRequestEntityTooLarge, CodeTooLarge, "avatar files are at most 8 MB")
		return
	}
	ip := clientip.Of(r, s.cfg.TrustProxy)
	if !s.allow("k:"+claims.Key, "a:"+ip) {
		fail(w, http.StatusTooManyRequests, CodeRateLimited, "too many avatar uploads; try again later")
		return
	}
	tmp, size, code, msg := s.receive(w, r, id)
	if code != 0 {
		if tmp != "" {
			_ = os.Remove(tmp)
		}
		fail(w, code, msg[0], msg[1])
		return
	}
	stored, err := s.add(id, tmp, size)
	if err != nil {
		_ = os.Remove(tmp)
		s.cfg.Log.Error("avatar not saved", "err", err)
		fail(w, http.StatusInternalServerError, CodeBadRequest, "cannot save the avatar")
		return
	}
	if !stored {
		writeJSON(w, http.StatusOK, map[string]string{"id": id}) // a twin upload won the race
		return
	}
	s.cfg.Log.Info("avatar shared", "id", id[:12], "bytes", size, "key", claims.Key[:min(8, len(claims.Key))], "space", claims.Space)
	writeJSON(w, http.StatusCreated, map[string]string{"id": id})
}

// receive streams the body into a temporary file in Dir while hashing it,
// then checks the hash and the budget. On failure code is the HTTP status
// and msg the error code and message.
func (s *Store) receive(w http.ResponseWriter, r *http.Request, id string) (tmp string, size int64, code int, msg [2]string) {
	f, err := os.CreateTemp(s.cfg.Dir, ".upload-*")
	if err != nil {
		s.cfg.Log.Error("avatar upload", "err", err)
		return "", 0, http.StatusInternalServerError, [2]string{CodeBadRequest, "cannot save the avatar"}
	}
	tmp = f.Name()
	h := sha256.New()
	// The deadline is wall-clock time, not cfg.Now (a test clock). Writers
	// that cannot set one (httptest.ResponseRecorder) are left as they are.
	_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(s.cfg.UploadTimeout))
	size, err = io.Copy(io.MultiWriter(f, h), http.MaxBytesReader(w, r.Body, s.cfg.Budget.Bytes))
	if err != nil {
		f.Close()
		var tooBig *http.MaxBytesError
		if errors.As(err, &tooBig) {
			return tmp, 0, http.StatusRequestEntityTooLarge, [2]string{CodeTooLarge, "avatar files are at most 8 MB"}
		}
		return tmp, 0, http.StatusBadRequest, [2]string{CodeBadRequest, "upload interrupted"}
	}
	if hex.EncodeToString(h.Sum(nil)) != id {
		f.Close()
		return tmp, 0, http.StatusBadRequest, [2]string{CodeHashMismatch, "the file's SHA-256 is not its name"}
	}
	stats, err := gltfstat.ReadAvatar(f, size, s.cfg.Budget)
	f.Close()
	if err != nil {
		return tmp, 0, http.StatusUnprocessableEntity, [2]string{CodeNotAvatar, "not a glTF binary or VRM file: " + err.Error()}
	}
	if p := stats.Problem(); p != "" {
		c := CodeOverBudget
		if !stats.Skinned {
			c = CodeNotAvatar
		}
		return tmp, 0, http.StatusUnprocessableEntity, [2]string{c, p}
	}
	return tmp, size, 0, msg
}

// add moves a checked upload into place. stored is false when the same
// avatar arrived meanwhile (tmp is then left for the caller to delete).
func (s *Store) add(id, tmp string, size int64) (stored bool, err error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.files[id] != nil {
		return false, nil
	}
	if err := os.Rename(tmp, s.path(id)); err != nil {
		return false, err
	}
	now := s.cfg.Now()
	s.files[id] = &entry{size: size, used: now, touched: now}
	s.total += size
	s.evict(id)
	return true, nil
}

func (s *Store) forget(id string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if e := s.files[id]; e != nil {
		s.total -= e.size
		delete(s.files, id)
	}
}

// evict deletes the least recently used files until the folder fits the
// quota, never keep. Called with mu held.
func (s *Store) evict(keep string) {
	if s.total <= s.cfg.QuotaBytes || s.cfg.QuotaBytes <= 0 {
		return
	}
	ids := make([]string, 0, len(s.files))
	for id := range s.files {
		if id != keep {
			ids = append(ids, id)
		}
	}
	sort.Slice(ids, func(i, j int) bool {
		a, b := s.files[ids[i]], s.files[ids[j]]
		return a.used.Before(b.used) || (a.used.Equal(b.used) && ids[i] < ids[j])
	})
	for _, id := range ids {
		if s.total <= s.cfg.QuotaBytes {
			return
		}
		if err := os.Remove(s.path(id)); err != nil && !errors.Is(err, os.ErrNotExist) {
			continue // open elsewhere (Windows); try the next one
		}
		s.total -= s.files[id].size
		delete(s.files, id)
	}
}

// allow applies PerHour to every one of keys (a person and an address)
// and counts the upload against all of them only when each has room.
func (s *Store) allow(keys ...string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.cfg.Now()
	cut := now.Add(-time.Hour)
	for k, ts := range s.seen {
		if len(ts) > 0 && ts[len(ts)-1].Before(cut) {
			delete(s.seen, k)
		}
	}
	for _, k := range keys {
		recent := s.seen[k][:0]
		for _, t := range s.seen[k] {
			if t.After(cut) {
				recent = append(recent, t)
			}
		}
		s.seen[k] = recent
		if len(recent) >= s.cfg.PerHour {
			return false
		}
	}
	for _, k := range keys {
		s.seen[k] = append(s.seen[k], now)
	}
	return true
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	h := w.Header()
	h.Set("Content-Type", "application/json")
	h.Set("Cache-Control", "no-store")
	h.Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func fail(w http.ResponseWriter, status int, code, msg string) {
	writeJSON(w, status, map[string]string{"error": code, "message": msg})
}
