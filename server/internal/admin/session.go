package admin

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"net/http"
	"sync"
	"time"

	"github.com/josephlee222/webspace/server/internal/clientip"
	"github.com/josephlee222/webspace/server/internal/httpjson"
)

// Sign-in (0.4.0 R.7): POST /admin/api/login with the [admin] token gives
// a random session id in an HttpOnly, SameSite=Strict cookie for
// SessionLife; the token itself never sits in the browser. Five wrong
// tries a minute from one address, then 429 until the minute is up.
// Changing the token in wsd.toml (and Reload config) signs every session
// out.
const (
	sessionCookie = "wsd_admin_session"
	// SessionLife is how long a sign-in lasts.
	SessionLife = 12 * time.Hour
	// MaxSessions bounds the signed-in browsers; the oldest go first.
	MaxSessions = 64
	// LoginTries is how many wrong tokens one address may send a minute.
	LoginTries = 5
)

// LoginRequest is the body of POST /admin/api/login.
type LoginRequest struct {
	Token string `json:"token"`
}

// SessionAnswer is GET /admin/api/session, which needs no sign-in: what
// the page should show.
type SessionAnswer struct {
	SignedIn bool `json:"signed_in"`
	Local    bool `json:"local"`     // on the server itself: no sign-in needed
	TokenSet bool `json:"token_set"` // [admin] token is set, so signing in can work
}

type session struct {
	token [32]byte // SHA-256 of the token it signed in with
	until time.Time
	at    time.Time
}

type sessions struct {
	mu    sync.Mutex
	list  map[string]session
	fails map[string][]time.Time // address -> wrong tries in the last minute
}

func newSessions() *sessions {
	return &sessions{list: map[string]session{}, fails: map[string][]time.Time{}}
}

// open makes a session for token and returns its id.
func (s *sessions) open(token string, now time.Time) string {
	var b [32]byte
	_, _ = rand.Read(b[:])
	id := base64.RawURLEncoding.EncodeToString(b[:])
	s.mu.Lock()
	defer s.mu.Unlock()
	for k, v := range s.list {
		if !now.Before(v.until) {
			delete(s.list, k)
		}
	}
	for len(s.list) >= MaxSessions {
		oldest := ""
		for k, v := range s.list {
			if oldest == "" || v.at.Before(s.list[oldest].at) {
				oldest = k
			}
		}
		delete(s.list, oldest)
	}
	s.list[id] = session{token: sha256.Sum256([]byte(token)), until: now.Add(SessionLife), at: now}
	return id
}

// valid reports whether id is a live session made with token (the current
// one: a changed token ends every session).
func (s *sessions) valid(id, token string, now time.Time) bool {
	if id == "" || token == "" {
		return false
	}
	want := sha256.Sum256([]byte(token))
	s.mu.Lock()
	defer s.mu.Unlock()
	v, ok := s.list[id]
	if !ok {
		return false
	}
	if !now.Before(v.until) || subtle.ConstantTimeCompare(v.token[:], want[:]) != 1 {
		delete(s.list, id)
		return false
	}
	return true
}

func (s *sessions) close(id string) {
	s.mu.Lock()
	delete(s.list, id)
	s.mu.Unlock()
}

// blocked reports whether addr used up its wrong tries this minute.
func (s *sessions) blocked(addr string, now time.Time) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.recentLocked(addr, now)) >= LoginTries
}

func (s *sessions) failed(addr string, now time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.fails) >= 4096 {
		for k := range s.fails {
			if len(s.recentLocked(k, now)) == 0 {
				delete(s.fails, k)
			}
		}
	}
	s.fails[addr] = append(s.recentLocked(addr, now), now)
}

func (s *sessions) recentLocked(addr string, now time.Time) []time.Time {
	list := s.fails[addr]
	keep := list[:0]
	for _, t := range list {
		if now.Sub(t) < time.Minute {
			keep = append(keep, t)
		}
	}
	if len(keep) == 0 {
		delete(s.fails, addr)
		return nil
	}
	s.fails[addr] = keep
	return keep
}

// token is the [admin] token now (re-read on Reload config when TokenNow
// is set).
func (h *Handler) token() string {
	if h.cfg.TokenNow != nil {
		return h.cfg.TokenNow()
	}
	return h.cfg.Token
}

func (h *Handler) clientAddr(r *http.Request) string {
	return clientip.Of(r, h.cfg.TrustProxy)
}

func (h *Handler) setSessionCookie(w http.ResponseWriter, r *http.Request, id string, life time.Duration) {
	http.SetCookie(w, &http.Cookie{
		Name: sessionCookie, Value: id, Path: Prefix, HttpOnly: true, Secure: isHTTPS(r),
		SameSite: http.SameSiteStrictMode, MaxAge: int(life / time.Second),
	})
}

func (h *Handler) login(w http.ResponseWriter, r *http.Request) {
	if r.Header.Get(CSRFHeader) == "" {
		http.Error(w, "admin: missing "+CSRFHeader+" header", http.StatusForbidden)
		return
	}
	now := h.cfg.Now()
	addr := h.clientAddr(r)
	if h.sessions.blocked(addr, now) {
		w.Header().Set("Retry-After", "60")
		http.Error(w, "too many wrong tokens; try again in a minute", http.StatusTooManyRequests)
		return
	}
	var q LoginRequest
	if !readJSON(w, r, &q) {
		return
	}
	if !h.tokenOK(q.Token) {
		h.sessions.failed(addr, now)
		h.cfg.Log.Warn("admin: wrong token", "remote", addr)
		http.Error(w, "wrong admin token", http.StatusForbidden)
		return
	}
	h.setSessionCookie(w, r, h.sessions.open(q.Token, now), SessionLife)
	h.cfg.Log.Info("admin: signed in", "remote", addr)
	httpjson.Write(w, http.StatusOK, map[string]bool{"ok": true})
}

func (h *Handler) logout(w http.ResponseWriter, r *http.Request) {
	if c, err := r.Cookie(sessionCookie); err == nil {
		h.sessions.close(c.Value)
	}
	h.setSessionCookie(w, r, "", -time.Second)
	httpjson.Write(w, http.StatusOK, map[string]bool{"ok": true})
}

func (h *Handler) sessionInfo(w http.ResponseWriter, r *http.Request) {
	httpjson.Write(w, http.StatusOK, SessionAnswer{SignedIn: h.allowed(r), Local: isLocal(r), TokenSet: h.token() != ""})
}
