// Package handover carries a visitor's key for this server from the app to a
// browser (docs/identity.md, "In a browser"). The browser asks for a code and
// shows it as a QR code; the app, once its owner agrees, leaves a message
// under that code; the browser picks it up. The message is sealed to a key
// only the browser has, so wsd just keeps it for a moment and can't read it.
//
//	POST /api/handover        -> 201 {"id", "read", "expires_in"}
//	PUT  /api/handover/{id}   {"message"} -> 204 (the app)
//	GET  /api/handover/{id}   Authorization: Bearer <read>
//	                          -> 200 {"message"} once, 202 while there is none
//
// A code works once and for Lifetime. Everything is in memory: after a
// restart the browser asks for a new code.
package handover

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/josephlee222/webspace/server/internal/clientip"
	"github.com/josephlee222/webspace/server/internal/httpjson"
	"github.com/josephlee222/webspace/server/internal/ratelimit"
)

const (
	// Path is the API's address.
	Path = "/api/handover"
	// Lifetime is how long a code can be used.
	Lifetime = 2 * time.Minute
	// MaxOpen bounds the codes waiting on the whole server.
	MaxOpen = 4096
	// PerMinute is how many codes, and how many deliveries, one address gets.
	PerMinute = 20

	// maxMessage is a sealed key, a name and an avatar, in base64url.
	maxMessage = 4096
	maxBody    = maxMessage + 256
	idBytes    = 16
)

// Config is what the service needs.
type Config struct {
	TrustProxy bool
	Now        func() time.Time // nil: the clock
}

type entry struct {
	read    string
	expires time.Time
	message string
	used    bool // the app has left its message; it stays used until it expires
}

// Service keeps the open codes.
type Service struct {
	cfg   Config
	asks  *ratelimit.Buckets
	gives *ratelimit.Buckets

	mu   sync.Mutex
	open map[string]*entry
}

// New makes the service.
func New(cfg Config) *Service {
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	return &Service{cfg: cfg, open: map[string]*entry{},
		asks:  ratelimit.NewBuckets(PerMinute, PerMinute).WithClock(cfg.Now),
		gives: ratelimit.NewBuckets(PerMinute, PerMinute).WithClock(cfg.Now)}
}

// Register adds the API to mux.
func (s *Service) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST "+Path, s.ask)
	mux.HandleFunc("PUT "+Path+"/{id}", s.give)
	mux.HandleFunc("GET "+Path+"/{id}", s.take)
}

func (s *Service) allowed(w http.ResponseWriter, r *http.Request, b *ratelimit.Buckets) bool {
	ok, wait := b.Allow(clientip.Of(r, s.cfg.TrustProxy))
	if !ok {
		w.Header().Set("Retry-After", strconv.Itoa(int(wait/time.Second)+1))
		httpjson.Fail(w, http.StatusTooManyRequests, "busy", "too many codes from this address; try again shortly")
	}
	return ok
}

func secret() string {
	b := make([]byte, idBytes)
	_, _ = rand.Read(b) // never fails (crypto/rand)
	return base64.RawURLEncoding.EncodeToString(b)
}

// ask gives a browser a code, and the word that lets only it pick up the
// message.
func (s *Service) ask(w http.ResponseWriter, r *http.Request) {
	if !s.allowed(w, r, s.asks) {
		return
	}
	now := s.cfg.Now()
	id, e := secret(), &entry{read: secret(), expires: now.Add(Lifetime)}
	s.mu.Lock()
	for k, v := range s.open {
		if !now.Before(v.expires) {
			delete(s.open, k)
		}
	}
	full := len(s.open) >= MaxOpen
	if !full {
		s.open[id] = e
	}
	s.mu.Unlock()
	if full {
		httpjson.Fail(w, http.StatusServiceUnavailable, "busy", "too many codes are open on this server; try again shortly")
		return
	}
	httpjson.Write(w, http.StatusCreated, map[string]any{"id": id, "read": e.read, "expires_in": int(Lifetime / time.Second)})
}

// find is the entry of the request's id while it lasts. Callers hold mu.
func (s *Service) find(r *http.Request) *entry {
	e := s.open[r.PathValue("id")]
	if e == nil || !s.cfg.Now().Before(e.expires) {
		return nil
	}
	return e
}

func gone(w http.ResponseWriter) {
	httpjson.Fail(w, http.StatusNotFound, "gone", "this code is too old")
}

// give takes the app's message.
func (s *Service) give(w http.ResponseWriter, r *http.Request) {
	if !s.allowed(w, r, s.gives) {
		return
	}
	var body struct {
		Message string `json:"message"`
	}
	if err := httpjson.Read(w, r, maxBody, &body); err != nil {
		httpjson.Fail(w, httpjson.Status(err), "bad_request", "the message can't be read")
		return
	}
	if b, err := base64.RawURLEncoding.DecodeString(body.Message); err != nil || len(b) == 0 || len(body.Message) > maxMessage {
		httpjson.Fail(w, http.StatusBadRequest, "bad_request", "the message is not base64url or too long")
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	switch e := s.find(r); {
	case e == nil:
		gone(w)
	case e.used:
		httpjson.Fail(w, http.StatusConflict, "used", "this code was used already")
	default:
		e.message, e.used = body.Message, true
		w.WriteHeader(http.StatusNoContent)
	}
}

// take answers the browser that asked: the message, once.
func (s *Service) take(w http.ResponseWriter, r *http.Request) {
	word, _ := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	w.Header().Set("Cache-Control", "no-store")
	s.mu.Lock()
	defer s.mu.Unlock()
	e := s.find(r)
	switch {
	case e == nil || subtle.ConstantTimeCompare([]byte(word), []byte(e.read)) != 1:
		gone(w)
	case !e.used:
		w.WriteHeader(http.StatusAccepted)
	case e.message == "":
		gone(w)
	default:
		message := e.message
		e.message = ""
		httpjson.Write(w, http.StatusOK, map[string]any{"message": message})
	}
}
