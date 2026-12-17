// Package auth runs the identity challenge and issues session tokens.
//
// A client proves it holds an Ed25519 key, then gets a short-lived token for
// one space on this host:
//
//	POST /api/session        {"space":"/plaza","key":"<base64url pubkey>"}
//	                      -> {"nonce":"<base64url>","expires_in":60}
//	POST /api/session/verify {"nonce":"…","signature":"<base64url>","password":"…"}
//	                      -> {"token":"<JWT>","expires_in":3600,"room":"wss://host/rt"}
//
// The signature covers SignedMessage(host, space, nonce), so a signature
// made for one server or space cannot be replayed on another. Each nonce
// works once and only for the key and space it was issued to.
//
// Access modes per space: open (anyone), password (asked once per key, then
// the key is remembered until wsd restarts) and allowlist (listed keys only).
package auth

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
)

// Lifetimes and limits.
const (
	NonceTTL   = 60 * time.Second
	TokenTTL   = time.Hour
	MaxPending = 4096 // outstanding nonces; more answers 503
	MaxKnown   = 65536
	maxBody    = 4 << 10
)

// SignedMessage is what the client signs with its identity key.
func SignedMessage(host, space, nonce string) []byte {
	return []byte("webspace-session-v1\n" + host + "\n" + space + "\n" + nonce)
}

// Rules looks up the access settings of a served space.
type Rules interface {
	Space(path string) (config.Space, bool)
}

// RulesFunc adapts a function to Rules.
type RulesFunc func(path string) (config.Space, bool)

// Space implements Rules.
func (f RulesFunc) Space(path string) (config.Space, bool) { return f(path) }

type pending struct {
	key     ed25519.PublicKey
	keyText string
	space   string
	host    string
	expires time.Time
}

// Service is the session API. It is safe for concurrent use.
type Service struct {
	log   *slog.Logger
	rules Rules
	sign  signer
	now   func() time.Time

	// Banned, when set, refuses keys at verify (wsd.toml bans and bans
	// issued at runtime).
	Banned func(key string) bool
	// Avatars, when set, is the path where this server shares avatars
	// (internal/avatars); verify answers carry it as "avatars" so apps
	// know they can upload theirs and fetch others'.
	Avatars string

	mu      sync.Mutex
	pending map[string]pending
	known   map[string]bool // space + "\x00" + key that passed a password
}

// New creates a Service with a fresh random signing secret, so tokens die
// with the process; clients just ask again.
func New(log *slog.Logger, rules Rules) *Service {
	secret := make([]byte, 32)
	if _, err := rand.Read(secret); err != nil {
		panic(err)
	}
	return &Service{
		log: log, rules: rules, sign: signer{secret}, now: time.Now,
		pending: map[string]pending{}, known: map[string]bool{},
	}
}

// Verify checks a session token and returns its claims.
func (s *Service) Verify(token string) (Claims, error) {
	return s.sign.verify(token, s.now())
}

// Issue makes a token directly, without the challenge. For tests and tools
// (the load bot runs in-process with the server in CI).
func (s *Service) Issue(key, space, host string) (string, error) {
	now := s.now()
	return s.sign.issue(Claims{Key: key, Space: space, Host: host, IAT: now.Unix(), EXP: now.Add(TokenTTL).Unix()})
}

// Register adds the two endpoints to mux.
func (s *Service) Register(mux *http.ServeMux) {
	mux.HandleFunc("POST "+config.Reserved[0]+"/session", s.handleChallenge)
	mux.HandleFunc("POST "+config.Reserved[0]+"/session/verify", s.handleVerify)
}

type challengeReq struct {
	Space string `json:"space"`
	Key   string `json:"key"`
}

type verifyReq struct {
	Nonce     string `json:"nonce"`
	Signature string `json:"signature"`
	Password  string `json:"password,omitempty"`
}

// Error codes in {"error": code, "message": text} answers.
const (
	CodeBadRequest       = "bad_request"
	CodeNoSpace          = "no_space"
	CodeBadSignature     = "bad_signature"
	CodePasswordRequired = "password_required"
	CodeWrongPassword    = "wrong_password"
	CodeNotAllowed       = "not_allowed"
	CodeBanned           = "banned"
	CodeBusy             = "busy"
)

func (s *Service) handleChallenge(w http.ResponseWriter, r *http.Request) {
	var req challengeReq
	if !readJSON(w, r, &req) {
		return
	}
	keyBytes, err := base64.RawURLEncoding.DecodeString(req.Key)
	if err != nil || len(keyBytes) != ed25519.PublicKeySize {
		fail(w, http.StatusBadRequest, CodeBadRequest, "key must be a base64url Ed25519 public key")
		return
	}
	sp, err := config.CleanPath(req.Space)
	if err != nil {
		fail(w, http.StatusBadRequest, CodeBadRequest, "space must be a path like /plaza")
		return
	}
	if _, ok := s.rules.Space(sp); !ok {
		fail(w, http.StatusNotFound, CodeNoSpace, "no space at "+sp)
		return
	}
	raw := make([]byte, 32)
	_, _ = rand.Read(raw)
	nonce := base64.RawURLEncoding.EncodeToString(raw)
	now := s.now()

	s.mu.Lock()
	if len(s.pending) >= MaxPending {
		for n, p := range s.pending {
			if now.After(p.expires) {
				delete(s.pending, n)
			}
		}
	}
	if len(s.pending) >= MaxPending {
		s.mu.Unlock()
		w.Header().Set("Retry-After", "5")
		fail(w, http.StatusServiceUnavailable, CodeBusy, "too many pending sessions")
		return
	}
	s.pending[nonce] = pending{
		key: keyBytes, keyText: req.Key, space: sp, host: r.Host, expires: now.Add(NonceTTL),
	}
	s.mu.Unlock()
	writeJSON(w, http.StatusOK, map[string]any{"nonce": nonce, "expires_in": int(NonceTTL.Seconds())})
}

func (s *Service) handleVerify(w http.ResponseWriter, r *http.Request) {
	var req verifyReq
	if !readJSON(w, r, &req) {
		return
	}
	now := s.now()
	s.mu.Lock()
	p, ok := s.pending[req.Nonce]
	delete(s.pending, req.Nonce) // single use, whatever happens next
	s.mu.Unlock()
	if !ok || now.After(p.expires) || p.host != r.Host {
		fail(w, http.StatusUnauthorized, CodeBadSignature, "unknown or expired nonce")
		return
	}
	sig, err := base64.RawURLEncoding.DecodeString(req.Signature)
	if err != nil || len(sig) != ed25519.SignatureSize ||
		!ed25519.Verify(p.key, SignedMessage(p.host, p.space, req.Nonce), sig) {
		fail(w, http.StatusUnauthorized, CodeBadSignature, "signature does not match the key")
		return
	}
	sp, ok := s.rules.Space(p.space)
	if !ok {
		fail(w, http.StatusNotFound, CodeNoSpace, "no space at "+p.space)
		return
	}
	if code, msg := s.admit(sp, p.keyText, req.Password); code != "" {
		status := http.StatusForbidden
		if code == CodePasswordRequired || code == CodeWrongPassword {
			status = http.StatusUnauthorized
		}
		fail(w, status, code, msg)
		return
	}
	tok, err := s.sign.issue(Claims{
		Key: p.keyText, Space: p.space, Host: p.host, IAT: now.Unix(), EXP: now.Add(TokenTTL).Unix(),
	})
	if err != nil {
		fail(w, http.StatusInternalServerError, CodeBadRequest, "cannot issue token")
		return
	}
	answer := map[string]any{"token": tok, "expires_in": int(TokenTTL.Seconds()), "room": RoomURL(r)}
	if s.Avatars != "" {
		answer["avatars"] = s.Avatars
	}
	writeJSON(w, http.StatusOK, answer)
}

// admit applies the space's access mode. It returns an error code and
// message, or "" when the key may join.
func (s *Service) admit(sp config.Space, key, password string) (string, string) {
	if s.Banned != nil && s.Banned(key) {
		return CodeBanned, "this key is banned from this server"
	}
	switch sp.Auth {
	case "allowlist":
		if !slices.Contains(sp.Allow, key) {
			return CodeNotAllowed, "this space only admits listed keys"
		}
	case "password":
		id := sp.Path + "\x00" + key
		s.mu.Lock()
		known := s.known[id]
		s.mu.Unlock()
		if known {
			return "", ""
		}
		if password == "" {
			return CodePasswordRequired, "this space needs a password"
		}
		// Compare fixed-length hashes so timing reveals nothing about length.
		a, b := sha256.Sum256([]byte(password)), sha256.Sum256([]byte(sp.Password))
		if subtle.ConstantTimeCompare(a[:], b[:]) != 1 {
			return CodeWrongPassword, "wrong password"
		}
		s.mu.Lock()
		if len(s.known) >= MaxKnown {
			clear(s.known) // bounded memory; affected users type it once more
		}
		s.known[id] = true
		s.mu.Unlock()
	}
	return "", ""
}

// RoomURL is the WebSocket address of the realtime endpoint for request r.
// Behind a TLS proxy (Coolify, Caddy) X-Forwarded-Proto says https.
func RoomURL(r *http.Request) string {
	scheme := "ws"
	if r.TLS != nil || strings.EqualFold(r.Header.Get("X-Forwarded-Proto"), "https") {
		scheme = "wss"
	}
	return scheme + "://" + r.Host + config.Reserved[1]
}

func readJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody))
	if err := dec.Decode(v); err != nil {
		var tooBig *http.MaxBytesError
		if errors.As(err, &tooBig) {
			fail(w, http.StatusRequestEntityTooLarge, CodeBadRequest, "body too large")
		} else {
			fail(w, http.StatusBadRequest, CodeBadRequest, "body must be a JSON object")
		}
		return false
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
