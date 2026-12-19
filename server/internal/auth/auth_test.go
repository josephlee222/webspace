package auth

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
)

type client struct {
	pub  string
	priv ed25519.PrivateKey
}

func newClient(t *testing.T) client {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return client{base64.RawURLEncoding.EncodeToString(pub), priv}
}

var b64 = base64.RawURLEncoding

func newService(t *testing.T, spaces ...config.Space) (*Service, http.Handler) {
	t.Helper()
	by := map[string]config.Space{}
	for _, s := range spaces {
		by[s.Path] = s
	}
	s := New(slog.New(slog.DiscardHandler), RulesFunc(func(p string) (config.Space, bool) {
		sp, ok := by[p]
		return sp, ok
	}))
	mux := http.NewServeMux()
	s.Register(mux)
	return s, mux
}

func post(t *testing.T, h http.Handler, path string, body any) (int, map[string]any) {
	t.Helper()
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
	req.Host = "spaces.example"
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &out)
	return rec.Code, out
}

// join runs the whole challenge and returns the verify status and answer.
func join(t *testing.T, h http.Handler, c client, space, password string) (int, map[string]any) {
	t.Helper()
	code, ch := post(t, h, "/api/session", map[string]string{"space": space, "key": c.pub})
	if code != http.StatusOK {
		t.Fatalf("challenge: %d %v", code, ch)
	}
	nonce := ch["nonce"].(string)
	sig := ed25519.Sign(c.priv, SignedMessage("spaces.example", space, nonce))
	return post(t, h, "/api/session/verify", map[string]string{
		"nonce": nonce, "signature": b64.EncodeToString(sig), "password": password,
	})
}

func TestOpenSpaceIssuesToken(t *testing.T) {
	s, h := newService(t, config.Space{Path: "/plaza", Auth: "open"})
	c := newClient(t)
	code, out := join(t, h, c, "/plaza", "")
	if code != http.StatusOK {
		t.Fatalf("verify: %d %v", code, out)
	}
	if out["room"] != "ws://spaces.example/rt" {
		t.Errorf("room %v", out["room"])
	}
	claims, err := s.Verify(out["token"].(string))
	if err != nil || claims.Key != c.pub || claims.Space != "/plaza" || claims.Host != "spaces.example" {
		t.Fatalf("claims %+v err %v", claims, err)
	}
}

func TestNonceIsSingleUseAndBound(t *testing.T) {
	_, h := newService(t, config.Space{Path: "/plaza", Auth: "open"}, config.Space{Path: "/other", Auth: "open"})
	c := newClient(t)
	_, ch := post(t, h, "/api/session", map[string]string{"space": "/plaza", "key": c.pub})
	nonce := ch["nonce"].(string)

	// Signed for another space: rejected, and the nonce is spent.
	bad := ed25519.Sign(c.priv, SignedMessage("spaces.example", "/other", nonce))
	if code, _ := post(t, h, "/api/session/verify", map[string]string{"nonce": nonce, "signature": b64.EncodeToString(bad)}); code != http.StatusUnauthorized {
		t.Fatalf("wrong-space signature: %d", code)
	}
	good := ed25519.Sign(c.priv, SignedMessage("spaces.example", "/plaza", nonce))
	if code, _ := post(t, h, "/api/session/verify", map[string]string{"nonce": nonce, "signature": b64.EncodeToString(good)}); code != http.StatusUnauthorized {
		t.Fatalf("reused nonce: %d", code)
	}

	// Another key cannot use someone else's nonce.
	_, ch = post(t, h, "/api/session", map[string]string{"space": "/plaza", "key": c.pub})
	other := newClient(t)
	sig := ed25519.Sign(other.priv, SignedMessage("spaces.example", "/plaza", ch["nonce"].(string)))
	if code, _ := post(t, h, "/api/session/verify", map[string]string{"nonce": ch["nonce"].(string), "signature": b64.EncodeToString(sig)}); code != http.StatusUnauthorized {
		t.Fatalf("foreign signature: %d", code)
	}
}

func TestNonceExpires(t *testing.T) {
	s, h := newService(t, config.Space{Path: "/plaza", Auth: "open"})
	now := time.Unix(1_700_000_000, 0)
	s.now = func() time.Time { return now }
	c := newClient(t)
	_, ch := post(t, h, "/api/session", map[string]string{"space": "/plaza", "key": c.pub})
	now = now.Add(NonceTTL + time.Second)
	sig := ed25519.Sign(c.priv, SignedMessage("spaces.example", "/plaza", ch["nonce"].(string)))
	if code, _ := post(t, h, "/api/session/verify", map[string]string{"nonce": ch["nonce"].(string), "signature": b64.EncodeToString(sig)}); code != http.StatusUnauthorized {
		t.Fatalf("expired nonce: %d", code)
	}
}

func TestPasswordIsAskedOncePerKey(t *testing.T) {
	_, h := newService(t, config.Space{Path: "/club", Auth: "password", Password: "open sesame"})
	c := newClient(t)
	if code, out := join(t, h, c, "/club", ""); code != http.StatusUnauthorized || out["error"] != CodePasswordRequired {
		t.Fatalf("no password: %d %v", code, out)
	}
	if code, out := join(t, h, c, "/club", "nope"); code != http.StatusUnauthorized || out["error"] != CodeWrongPassword {
		t.Fatalf("wrong password: %d %v", code, out)
	}
	if code, out := join(t, h, c, "/club", "open sesame"); code != http.StatusOK {
		t.Fatalf("right password: %d %v", code, out)
	}
	if code, out := join(t, h, c, "/club", ""); code != http.StatusOK {
		t.Fatalf("remembered key: %d %v", code, out)
	}
	if code, _ := join(t, h, newClient(t), "/club", ""); code != http.StatusUnauthorized {
		t.Fatalf("new key without password: %d", code)
	}
}

func TestAllowlist(t *testing.T) {
	in, out := newClient(t), newClient(t)
	_, h := newService(t, config.Space{Path: "/vip", Auth: "allowlist", Allow: []string{in.pub}})
	if code, body := join(t, h, in, "/vip", ""); code != http.StatusOK {
		t.Fatalf("listed key: %d %v", code, body)
	}
	if code, body := join(t, h, out, "/vip", ""); code != http.StatusForbidden || body["error"] != CodeNotAllowed {
		t.Fatalf("unlisted key: %d %v", code, body)
	}
}

func TestBadRequests(t *testing.T) {
	_, h := newService(t, config.Space{Path: "/plaza", Auth: "open"})
	c := newClient(t)
	cases := []struct {
		body any
		want int
	}{
		{map[string]string{"space": "/plaza", "key": "short"}, http.StatusBadRequest},
		{map[string]string{"space": "plaza", "key": c.pub}, http.StatusBadRequest},
		{map[string]string{"space": "/missing", "key": c.pub}, http.StatusNotFound},
		{"not an object", http.StatusBadRequest},
		{map[string]string{"space": strings.Repeat("a", 5000)}, http.StatusRequestEntityTooLarge},
	}
	for _, tc := range cases {
		if code, _ := post(t, h, "/api/session", tc.body); code != tc.want {
			t.Errorf("%v: %d, want %d", tc.body, code, tc.want)
		}
	}
	req := httptest.NewRequest(http.MethodGet, "/api/session", nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusMethodNotAllowed {
		t.Errorf("GET: %d", rec.Code)
	}
}

func TestTokenChecks(t *testing.T) {
	s, _ := newService(t)
	tok, _ := s.Issue("k", "/plaza", "h")
	if _, err := s.Verify(tok); err != nil {
		t.Fatal(err)
	}
	parts := strings.Split(tok, ".")
	forged := parts[0] + "." + b64.EncodeToString([]byte(`{"sub":"k","spc":"/admin","exp":9999999999}`)) + "." + parts[2]
	none := b64.EncodeToString([]byte(`{"alg":"none","typ":"JWT"}`)) + "." + parts[1] + "."
	for _, bad := range []string{"", "a.b", forged, none, tok + "x"} {
		if _, err := s.Verify(bad); err == nil {
			t.Errorf("accepted %q", bad)
		}
	}
	s.now = func() time.Time { return time.Now().Add(TokenTTL + time.Minute) }
	if _, err := s.Verify(tok); err != ErrExpiredToken {
		t.Errorf("expired token: %v", err)
	}
	if c, err := s.VerifyWithGrace(tok, time.Hour); err != nil || c.Key == "" {
		t.Errorf("within the grace: %v", err)
	}
	if _, err := s.VerifyWithGrace(forged, time.Hour); err == nil {
		t.Error("grace accepted a forged token")
	}
	s.now = func() time.Time { return time.Now().Add(TokenTTL + 2*time.Hour) }
	if _, err := s.VerifyWithGrace(tok, time.Hour); err != ErrExpiredToken {
		t.Errorf("past the grace: %v", err)
	}
	other, _ := newService(t)
	if _, err := other.Verify(tok); err == nil {
		t.Error("token from another server accepted")
	}
}

func TestRoomURLBehindTLSProxy(t *testing.T) {
	r := httptest.NewRequest(http.MethodPost, "/api/session/verify", nil)
	r.Host = "webspace.example"
	r.Header.Set("X-Forwarded-Proto", "https")
	if got := RoomURL(r); got != "wss://webspace.example/rt" {
		t.Fatal(got)
	}
}

func TestBannedKeyIsRefused(t *testing.T) {
	s, h := newService(t, config.Space{Path: "/plaza", Auth: "open"})
	bad := newClient(t)
	s.Banned = func(k string) bool { return k == bad.pub }
	if code, out := join(t, h, bad, "/plaza", ""); code != http.StatusForbidden || out["error"] != CodeBanned {
		t.Fatalf("banned: %d %v", code, out)
	}
	if code, _ := join(t, h, newClient(t), "/plaza", ""); code != http.StatusOK {
		t.Fatalf("other key: %d", code)
	}
}

// postFrom is post from another client address.
func postFrom(t *testing.T, h http.Handler, addr, path string, body any) (int, http.Header, map[string]any) {
	t.Helper()
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
	req.Host = "spaces.example"
	req.RemoteAddr = addr + ":5000"
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var out map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &out)
	return rec.Code, rec.Header(), out
}

func joinFrom(t *testing.T, h http.Handler, addr string, c client, space, password string) (int, http.Header, map[string]any) {
	t.Helper()
	code, _, ch := postFrom(t, h, addr, "/api/session", map[string]string{"space": space, "key": c.pub})
	if code != http.StatusOK {
		t.Fatalf("challenge from %s: %d %v", addr, code, ch)
	}
	nonce := ch["nonce"].(string)
	sig := ed25519.Sign(c.priv, SignedMessage("spaces.example", space, nonce))
	return postFrom(t, h, addr, "/api/session/verify", map[string]string{
		"nonce": nonce, "signature": b64.EncodeToString(sig), "password": password,
	})
}

// One address asking for nonces it never answers can't use up the server's
// pending nonces for everyone else (it once could: 4,096 in a minute).
func TestOneAddressCannotStarveAnother(t *testing.T) {
	by := config.Space{Path: "/plaza", Auth: "open"}
	s := New(slog.New(slog.DiscardHandler), RulesFunc(func(p string) (config.Space, bool) { return by, p == "/plaza" }))
	s.PerAddress = 4
	mux := http.NewServeMux()
	s.Register(mux)
	c := newClient(t)
	ask := map[string]string{"space": "/plaza", "key": c.pub}
	for i := range 4 {
		if code, _, out := postFrom(t, mux, "198.51.100.7", "/api/session", ask); code != http.StatusOK {
			t.Fatalf("request %d: %d %v", i+1, code, out)
		}
	}
	code, hdr, out := postFrom(t, mux, "198.51.100.7", "/api/session", ask)
	if code != http.StatusTooManyRequests || out["error"] != CodeBusy || hdr.Get("Retry-After") == "" {
		t.Fatalf("fifth request: %d %v (Retry-After %q), want 429 busy", code, out, hdr.Get("Retry-After"))
	}
	if code, _, out := joinFrom(t, mux, "203.0.113.9", newClient(t), "/plaza", ""); code != http.StatusOK {
		t.Fatalf("another address was refused: %d %v", code, out)
	}
	s.mu.Lock()
	pending, flooding := len(s.pending), s.perAddr["198.51.100.7"]
	s.mu.Unlock()
	if pending != 4 || flooding != 4 {
		t.Fatalf("pending %d (flooding address %d), want 4 and 4: answered nonces must be forgotten", pending, flooding)
	}
}

func TestWrongPasswordsLockOut(t *testing.T) {
	_, h := newService(t, config.Space{Path: "/club", Auth: "password", Password: "door"})
	c := newClient(t)
	for i := range FreePasswordTries {
		if code, _, out := joinFrom(t, h, "198.51.100.7", c, "/club", "guess"); out["error"] != CodeWrongPassword {
			t.Fatalf("try %d: %d %v, want wrong_password", i+1, code, out)
		}
	}
	code, hdr, out := joinFrom(t, h, "198.51.100.7", c, "/club", "guess")
	if code != http.StatusTooManyRequests || out["error"] != CodeTooManyTries || hdr.Get("Retry-After") != "60" {
		t.Fatalf("after %d wrong tries: %d %v (Retry-After %q), want 429 too_many_tries for 60 s",
			FreePasswordTries+1, code, out, hdr.Get("Retry-After"))
	}
	// Locked out even with the right password, and a new key from the same
	// address gets no fresh tries.
	if _, _, out := joinFrom(t, h, "198.51.100.7", c, "/club", "door"); out["error"] != CodeTooManyTries {
		t.Fatalf("right password while locked: %v, want too_many_tries", out)
	}
	if _, _, out := joinFrom(t, h, "198.51.100.7", newClient(t), "/club", "door"); out["error"] != CodeTooManyTries {
		t.Fatalf("new key from the locked address: %v, want too_many_tries", out)
	}
	// Someone else is not affected.
	if code, _, out := joinFrom(t, h, "203.0.113.9", newClient(t), "/club", "door"); code != http.StatusOK {
		t.Fatalf("another address with the right password: %d %v", code, out)
	}
}

func TestBannedAddressIsRefused(t *testing.T) {
	s, h := newService(t, config.Space{Path: "/plaza", Auth: "open"})
	s.BannedAddr = func(a string) bool { return a == "198.51.100.7" }
	code, _, out := postFrom(t, h, "198.51.100.7", "/api/session", map[string]string{"space": "/plaza", "key": newClient(t).pub})
	if code != http.StatusForbidden || out["error"] != CodeBanned {
		t.Fatalf("banned address: %d %v, want 403 banned", code, out)
	}
	if code, _, out := joinFrom(t, h, "203.0.113.9", newClient(t), "/plaza", ""); code != http.StatusOK {
		t.Fatalf("other address: %d %v", code, out)
	}
}

func TestVerifySaysWhenTheSpaceSaves(t *testing.T) {
	s, h := newService(t, config.Space{Path: "/farm", Auth: "open"}, config.Space{Path: "/plaza", Auth: "open"})
	s.Saves = func(space string) bool { return space == "/farm" }
	if _, out := join(t, h, newClient(t), "/farm", ""); out["saves"] != true {
		t.Errorf("farm answer %v", out)
	}
	if _, out := join(t, h, newClient(t), "/plaza", ""); out["saves"] != nil {
		t.Errorf("plaza answer %v", out)
	}
}
