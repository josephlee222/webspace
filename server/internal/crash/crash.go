// Package crash stores crash reports that apps send to POST /api/crash
// (plan M6.9). Apps send them only when their user turned reports on and
// named this server; wsd accepts them only when [crash] enables it. There
// is no central service: each report is one JSON file in Dir.
package crash

import (
	"crypto/rand"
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

	"github.com/josephlee222/webspace/server/internal/clientip"
)

// Path is the upload endpoint, under wsd's reserved /api.
const Path = "/api/crash"

// MaxBytes is the largest report accepted (the app sends at most 64 KiB of
// log plus a few fields).
const MaxBytes = 256 << 10

// DefaultReadTimeout bounds reading one report, so a stalled upload cannot
// hold a socket.
const DefaultReadTimeout = 10 * time.Second

// Config for New.
type Config struct {
	Log        *slog.Logger
	Dir        string
	MaxReports int  // oldest files are deleted past this
	PerHour    int  // reports per client address per hour
	TrustProxy bool // client address from X-Forwarded-For
	// ReadTimeout bounds reading one report; zero means DefaultReadTimeout.
	ReadTimeout time.Duration
	Now         func() time.Time
}

// Store receives and keeps reports.
type Store struct {
	cfg  Config
	mu   sync.Mutex
	seen map[string][]time.Time // client address -> recent report times
}

// New creates Dir if needed.
func New(cfg Config) (*Store, error) {
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	if cfg.Log == nil {
		cfg.Log = slog.New(slog.DiscardHandler)
	}
	if cfg.ReadTimeout <= 0 {
		cfg.ReadTimeout = DefaultReadTimeout
	}
	if err := os.MkdirAll(cfg.Dir, 0o750); err != nil {
		return nil, err
	}
	return &Store{cfg: cfg, seen: map[string][]time.Time{}}, nil
}

// Register adds POST /api/crash to mux.
func (s *Store) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST "+Path, s.serve)
}

func (s *Store) serve(w http.ResponseWriter, r *http.Request) {
	ip := clientip.Of(r, s.cfg.TrustProxy)
	if !s.allow(ip) {
		http.Error(w, "too many reports", http.StatusTooManyRequests)
		return
	}
	_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(s.cfg.ReadTimeout))
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, MaxBytes))
	if err != nil {
		var tooBig *http.MaxBytesError
		if errors.As(err, &tooBig) {
			http.Error(w, "report too large", http.StatusRequestEntityTooLarge)
		} else {
			http.Error(w, "report not received", http.StatusBadRequest)
		}
		return
	}
	var report map[string]any
	if err := json.Unmarshal(body, &report); err != nil || report == nil {
		http.Error(w, "a report is a JSON object", http.StatusBadRequest)
		return
	}
	// Server-side fields; the client's id is only a hint.
	report["received"] = s.cfg.Now().UTC().Format(time.RFC3339)
	name, err := s.save(report)
	if err != nil {
		s.cfg.Log.Error("crash report not saved", "err", err)
		http.Error(w, "cannot save", http.StatusInternalServerError)
		return
	}
	s.cfg.Log.Info("crash report", "file", name, "app", str(report["app_version"]), "os", str(report["os"]),
		"model", str(report["model"]), "crashed", report["crashed"] == true)
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusCreated)
	_ = json.NewEncoder(w).Encode(map[string]string{"id": strings.TrimSuffix(name, ".json")})
}

// allow applies PerHour to ip and forgets addresses idle for an hour.
func (s *Store) allow(ip string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.cfg.Now()
	cut := now.Add(-time.Hour)
	for k, ts := range s.seen {
		if len(ts) > 0 && ts[len(ts)-1].Before(cut) {
			delete(s.seen, k)
		}
	}
	recent := s.seen[ip][:0]
	for _, t := range s.seen[ip] {
		if t.After(cut) {
			recent = append(recent, t)
		}
	}
	if len(recent) >= s.cfg.PerHour {
		s.seen[ip] = recent
		return false
	}
	s.seen[ip] = append(recent, now)
	return true
}

func (s *Store) save(report map[string]any) (string, error) {
	data, err := json.MarshalIndent(report, "", "\t")
	if err != nil {
		return "", err
	}
	var rnd [4]byte
	_, _ = rand.Read(rnd[:])
	name := s.cfg.Now().UTC().Format("20060102-150405") + "-" + hex.EncodeToString(rnd[:]) + ".json"
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := os.WriteFile(filepath.Join(s.cfg.Dir, name), data, 0o640); err != nil {
		return "", err
	}
	s.trim()
	return name, nil
}

// trim deletes the oldest reports past MaxReports. Names start with the
// time, so name order is age order.
func (s *Store) trim() {
	names := s.List()
	for i := 0; i < len(names)-s.cfg.MaxReports; i++ {
		_ = os.Remove(filepath.Join(s.cfg.Dir, names[i]))
	}
}

// List returns the stored report files, oldest first.
func (s *Store) List() []string {
	entries, _ := os.ReadDir(s.cfg.Dir)
	var names []string
	for _, e := range entries {
		if !e.IsDir() && strings.HasSuffix(e.Name(), ".json") {
			names = append(names, e.Name())
		}
	}
	sort.Strings(names)
	return names
}

func str(v any) string {
	s, _ := v.(string)
	return s
}
