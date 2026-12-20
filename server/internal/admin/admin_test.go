package admin

import (
	"encoding/base64"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/room"
)

type fakeRooms struct {
	mu       sync.Mutex
	kicked   []KickRequest
	banned   map[string]time.Duration
	messages []MessageRequest
	closed   []CloseRequest
}

func (f *fakeRooms) LogicDebug(space string, instance uint16) (room.LogicDebug, bool) {
	if space != "/plaza" || instance != 1 {
		return room.LogicDebug{}, false
	}
	return room.LogicDebug{Status: "on", Running: true, State: map[string]any{"vars": map[string]any{"presses": 2}},
		Events: []string{"0.00s room.start"}}, true
}

func (f *fakeRooms) Details() []room.Detail {
	return []room.Detail{{Space: "/plaza", Instance: 1, Users: []room.User{{ID: 3, Name: "Ana", Key: testKey}}}}
}
func (f *fakeRooms) Bans() []room.Ban { return []room.Ban{} }
func (f *fakeRooms) Ban(key string, d time.Duration, address bool, reason, by string) (room.Ban, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.banned[key] = d
	b := room.Ban{Key: key, Reason: reason, By: by}
	if address {
		b.Address = "198.51.100.7"
	}
	return b, nil
}
func (f *fakeRooms) Unban(key string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	delete(f.banned, key)
	return nil
}
func (f *fakeRooms) Kick(space string, instance uint16, id uint32) {
	f.KickWith(space, instance, id, "")
}
func (f *fakeRooms) KickWith(space string, instance uint16, id uint32, reason string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.kicked = append(f.kicked, KickRequest{Space: space, Instance: instance, ID: id, Reason: reason})
}
func (f *fakeRooms) Message(space string, instance uint16, id uint32, text string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	if space != "/plaza" || instance != 1 {
		return false
	}
	f.messages = append(f.messages, MessageRequest{Space: space, Instance: instance, ID: id, Text: text})
	return true
}
func (f *fakeRooms) CloseRoom(space string, instance uint16, reason string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	if space != "/plaza" || instance != 1 {
		return false
	}
	f.closed = append(f.closed, CloseRequest{Space: space, Instance: instance, Reason: reason})
	return true
}
func (f *fakeRooms) PeakToday() int             { return 4 }
func (f *fakeRooms) Counters() (uint64, uint64) { return 10, 2048 }

var testKey = base64.RawURLEncoding.EncodeToString(make([]byte, 32))

const token = "0123456789abcdef-token"

func newTest(t *testing.T, tok string) (*Handler, *fakeRooms) {
	t.Helper()
	f := &fakeRooms{banned: map[string]time.Duration{}}
	h := New(Config{
		Token: tok, Version: "test", Rooms: f,
		Spaces: func() []config.Space {
			return []config.Space{{Path: "/vault", Dir: "vault", Auth: "password", Password: "hunter2", MaxUsers: 8}}
		},
		Reload: func() (bool, error) { return false, errors.New("bad toml") },
	})
	return h, f
}

const local = "127.0.0.1:5000"
const remote = "203.0.113.7:5000"

func do(h http.Handler, method, target, from string, body string, hdr map[string]string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, target, strings.NewReader(body))
	r.RemoteAddr = from
	for k, v := range hdr {
		r.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w
}

func TestLocalAllowed(t *testing.T) {
	h, _ := newTest(t, "")
	for _, from := range []string{local, "[::1]:5000"} {
		w := do(h, "GET", "/admin/api/status", from, "", nil)
		if w.Code != 200 {
			t.Fatalf("%s: %d %s", from, w.Code, w.Body)
		}
	}
}

func TestRefusesNonLocal(t *testing.T) {
	h, _ := newTest(t, "")
	cases := []struct {
		from string
		hdr  map[string]string
	}{
		{remote, nil},
		{"10.0.0.2:1", nil},
		// A reverse proxy on the same machine connects from loopback but
		// forwards someone else's request.
		{local, map[string]string{"X-Forwarded-For": "203.0.113.7"}},
		{local, map[string]string{"Forwarded": "for=203.0.113.7"}},
		{local, map[string]string{"X-Real-IP": "203.0.113.7"}},
	}
	for _, c := range cases {
		// The page itself answers with the sign-in page, never the admin page.
		if w := do(h, "GET", "/admin/", c.from, "", c.hdr); w.Code != 200 || !strings.Contains(w.Body.String(), "login-form") ||
			strings.Contains(w.Body.String(), "admin.js") {
			t.Fatalf("%s %v /admin/: %d, want the sign-in page", c.from, c.hdr, w.Code)
		}
		for _, p := range []string{"/admin/api/status", "/admin/api/rooms", "/admin/admin.js", "/admin/metrics"} {
			w := do(h, "GET", p, c.from, "", c.hdr)
			if w.Code != http.StatusForbidden {
				t.Fatalf("%s %v %s: got %d, want 403", c.from, c.hdr, p, w.Code)
			}
		}
	}
	w := do(h, "POST", "/admin/api/kick", remote, `{"space":"/plaza","instance":1,"id":3}`, map[string]string{CSRFHeader: "1"})
	if w.Code != http.StatusForbidden {
		t.Fatalf("remote kick: %d", w.Code)
	}
	// No token configured: a guessed token gets nothing.
	if w := do(h, "GET", "/admin/?token=anything-at-all-123", remote, "", nil); w.Code != http.StatusForbidden {
		t.Fatalf("token without config: %d", w.Code)
	}
}

func TestToken(t *testing.T) {
	h, _ := newTest(t, token)
	if w := do(h, "GET", "/admin/api/status", remote, "", map[string]string{"Authorization": "Bearer " + token}); w.Code != 200 {
		t.Fatalf("bearer: %d", w.Code)
	}
	if w := do(h, "GET", "/admin/api/status", remote, "", map[string]string{"Authorization": "Bearer nope-nope-nope-nope"}); w.Code != 403 {
		t.Fatalf("wrong bearer: %d", w.Code)
	}
	if w := do(h, "GET", "/admin/?token=wrong-wrong-wrong-wrong", remote, "", nil); w.Code != 403 {
		t.Fatalf("wrong login: %d", w.Code)
	}
	// An old ?token= link signs in once, as a session.
	w := do(h, "GET", "/admin/?token="+token, remote, "", nil)
	if w.Code != http.StatusSeeOther || w.Header().Get("Location") != "/admin/" {
		t.Fatalf("login: %d %q", w.Code, w.Header().Get("Location"))
	}
	ck := w.Result().Cookies()
	if len(ck) != 1 || !ck[0].HttpOnly || ck[0].SameSite != http.SameSiteStrictMode || ck[0].Path != "/admin" ||
		ck[0].Value == token || ck[0].MaxAge != int(SessionLife/time.Second) {
		t.Fatalf("cookie: %+v", ck)
	}
	r := httptest.NewRequest("GET", "/admin/api/rooms", nil)
	r.RemoteAddr = remote
	r.AddCookie(ck[0])
	rw := httptest.NewRecorder()
	h.ServeHTTP(rw, r)
	if rw.Code != 200 || !strings.Contains(rw.Body.String(), `"name":"Ana"`) {
		t.Fatalf("cookie rooms: %d %s", rw.Code, rw.Body)
	}
}

// Signing in with POST, the wrong-token limit, logging out, and a changed
// token ending sessions (0.4.0 R.7).
func TestSignIn(t *testing.T) {
	current := token
	h, _ := newTest(t, token)
	h.cfg.TokenNow = func() string { return current }
	csrf := map[string]string{CSRFHeader: "1"}
	if w := do(h, "POST", "/admin/api/login", remote, `{"token":"`+token+`"}`, nil); w.Code != 403 {
		t.Fatalf("login without the header: %d", w.Code)
	}
	w := do(h, "POST", "/admin/api/login", remote, `{"token":"`+token+`"}`, csrf)
	if w.Code != 200 {
		t.Fatalf("login: %d %s", w.Code, w.Body)
	}
	ck := w.Result().Cookies()[0]
	get := func(c *http.Cookie, from string) int {
		r := httptest.NewRequest("GET", "/admin/api/status", nil)
		r.RemoteAddr = from
		r.AddCookie(c)
		rw := httptest.NewRecorder()
		h.ServeHTTP(rw, r)
		return rw.Code
	}
	if get(ck, remote) != 200 {
		t.Fatal("session not let in")
	}
	if code := get(&http.Cookie{Name: sessionCookie, Value: "made-up"}, remote); code != 403 {
		t.Fatalf("made-up session: %d", code)
	}
	// A new token in wsd.toml ends the session.
	current = token + "-new"
	if get(ck, remote) != 403 {
		t.Fatal("session outlived a token change")
	}
	current = token

	// Five wrong tries a minute from one address, then 429 even for the
	// right token; another address is not held up.
	const other = "198.51.100.9:4000"
	for i := 0; i < LoginTries; i++ {
		if w := do(h, "POST", "/admin/api/login", other, `{"token":"wrong-wrong-wrong-wrong"}`, csrf); w.Code != 403 {
			t.Fatalf("wrong try %d: %d", i, w.Code)
		}
	}
	if w := do(h, "POST", "/admin/api/login", other, `{"token":"`+token+`"}`, csrf); w.Code != http.StatusTooManyRequests {
		t.Fatalf("after %d wrong tries: %d", LoginTries, w.Code)
	}
	w = do(h, "POST", "/admin/api/login", remote, `{"token":"`+token+`"}`, csrf)
	ck = w.Result().Cookies()[0]
	r := httptest.NewRequest("POST", "/admin/api/logout", strings.NewReader("{}"))
	r.RemoteAddr = remote
	r.Header.Set(CSRFHeader, "1")
	r.AddCookie(ck)
	h.ServeHTTP(httptest.NewRecorder(), r)
	if get(ck, remote) != 403 {
		t.Fatal("session outlived Log out")
	}
	if w := do(h, "GET", "/admin/api/session", remote, "", nil); !strings.Contains(w.Body.String(), `"signed_in":false`) ||
		!strings.Contains(w.Body.String(), `"token_set":true`) {
		t.Fatalf("session info: %s", w.Body)
	}
}

func TestStatsAndBroadcast(t *testing.T) {
	h, _ := newTest(t, "")
	var sent []string
	h.cfg.Broadcast = func(space, text string) int { sent = append(sent, space+"|"+text); return 2 }
	w := do(h, "POST", "/admin/api/broadcast", local, `{"text":"  Back in 5  "}`, map[string]string{CSRFHeader: "1"})
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"rooms":2`) || len(sent) != 1 || sent[0] != "|Back in 5" {
		t.Fatalf("broadcast: %d %s %v", w.Code, w.Body, sent)
	}
	if w := do(h, "POST", "/admin/api/broadcast", local, `{"text":" "}`, map[string]string{CSRFHeader: "1"}); w.Code != 400 {
		t.Fatalf("empty broadcast: %d", w.Code)
	}
	w = do(h, "GET", "/admin/api/stats", local, "", nil)
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"players":1`) || !strings.Contains(w.Body.String(), `"tick_ms_p95"`) {
		t.Fatalf("stats: %d %s", w.Code, w.Body)
	}
	w = do(h, "GET", "/admin/metrics", local, "", nil)
	if w.Code != 200 || !strings.Contains(w.Body.String(), "wsd_players 1\n") || !strings.HasPrefix(w.Header().Get("Content-Type"), "text/plain") {
		t.Fatalf("metrics: %d %s", w.Code, w.Body)
	}
}

func TestPostNeedsHeader(t *testing.T) {
	h, f := newTest(t, "")
	body := `{"space":"/plaza","instance":1,"id":3}`
	if w := do(h, "POST", "/admin/api/kick", local, body, nil); w.Code != http.StatusForbidden {
		t.Fatalf("no header: %d", w.Code)
	}
	if len(f.kicked) != 0 {
		t.Fatal("kicked without header")
	}
	if w := do(h, "POST", "/admin/api/kick", local, body, map[string]string{CSRFHeader: "1"}); w.Code != 200 {
		t.Fatalf("kick: %d %s", w.Code, w.Body)
	}
	if len(f.kicked) != 1 || f.kicked[0] != (KickRequest{Space: "/plaza", Instance: 1, ID: 3}) {
		t.Fatalf("kicked %+v", f.kicked)
	}
}

func TestBanChecks(t *testing.T) {
	h, f := newTest(t, "")
	hdr := map[string]string{CSRFHeader: "1"}
	for _, body := range []string{
		`{"key":"not-a-key","minutes":10}`,
		`{"key":"` + testKey + `","minutes":-1}`,
		`{"key":"` + testKey + `","minutes":99999999}`,
		`{"key":"` + testKey + `","extra":1}`,
		`not json`,
	} {
		if w := do(h, "POST", "/admin/api/ban", local, body, hdr); w.Code != http.StatusBadRequest {
			t.Fatalf("%s: %d", body, w.Code)
		}
	}
	big := `{"key":"` + strings.Repeat("a", 8<<10) + `"}`
	if w := do(h, "POST", "/admin/api/ban", local, big, hdr); w.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("big body: %d", w.Code)
	}
	if w := do(h, "POST", "/admin/api/ban", local, `{"key":"`+testKey+`","minutes":60}`, hdr); w.Code != 200 {
		t.Fatalf("ban: %d %s", w.Code, w.Body)
	}
	if f.banned[testKey] != time.Hour {
		t.Fatalf("banned %v", f.banned)
	}
	if w := do(h, "POST", "/admin/api/unban", local, `{"key":"`+testKey+`"}`, hdr); w.Code != 200 {
		t.Fatalf("unban: %d", w.Code)
	}
	if _, ok := f.banned[testKey]; ok {
		t.Fatal("still banned")
	}
}

func TestStatusHidesSecrets(t *testing.T) {
	h, _ := newTest(t, "")
	w := do(h, "GET", "/admin/api/status", local, "", nil)
	b := w.Body.String()
	if strings.Contains(b, "hunter2") {
		t.Fatal("status leaks a space password")
	}
	for _, want := range []string{`"path":"/vault"`, `"users":1`, `"rooms":1`, `"snapshot_bytes":2048`} {
		if !strings.Contains(b, want) {
			t.Fatalf("status lacks %s: %s", want, b)
		}
	}
}

func TestReloadReportsError(t *testing.T) {
	h, _ := newTest(t, "")
	w := do(h, "POST", "/admin/api/reload", local, "", map[string]string{CSRFHeader: "1"})
	if w.Code != 200 || !strings.Contains(w.Body.String(), "bad toml") {
		t.Fatalf("reload: %d %s", w.Code, w.Body)
	}
}

func TestPageAndHeaders(t *testing.T) {
	h, _ := newTest(t, "")
	mux := http.NewServeMux()
	h.Register(mux)
	if w := do(mux, "GET", "/admin", local, "", nil); w.Code != http.StatusMovedPermanently {
		t.Fatalf("/admin: %d", w.Code)
	}
	for p, want := range map[string]string{
		"/admin/":              "<title>wsd admin</title>",
		"/admin/api.js":        "X-WSD-Admin",
		"/admin/app.js":        "tab-overview.js",
		"/admin/tab-people.js": "People",
		"/admin/admin.css":     "--accent",
	} {
		w := do(mux, "GET", p, local, "", nil)
		if w.Code != 200 || !strings.Contains(w.Body.String(), want) {
			t.Fatalf("%s: %d", p, w.Code)
		}
		if w.Header().Get("X-Frame-Options") != "DENY" || !strings.Contains(w.Header().Get("Content-Security-Policy"), "frame-ancestors 'none'") {
			t.Fatalf("%s: missing security headers", p)
		}
		if w.Header().Get("Cache-Control") != "no-store" {
			t.Fatalf("%s: cacheable", p)
		}
	}
	for _, p := range []string{"/admin/secret.txt", "/admin/.hidden", "/admin/..%2fadmin.go"} {
		if w := do(mux, "GET", p, local, "", nil); w.Code != 404 {
			t.Fatalf("%s: %d", p, w.Code)
		}
	}
	if w := do(mux, "GET", "/admin/secret.txt", local, "", nil); w.Code != 404 {
		t.Fatalf("unknown file: %d", w.Code)
	}
}

func TestLogic(t *testing.T) {
	h, _ := newTest(t, "")
	w := do(h, "GET", "/admin/api/logic?space=/plaza&instance=1", local, "", nil)
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"presses":2`) || !strings.Contains(w.Body.String(), "room.start") {
		t.Fatalf("logic: %d %s", w.Code, w.Body)
	}
	if w := do(h, "GET", "/admin/api/logic?space=/plaza&instance=2", local, "", nil); w.Code != http.StatusNotFound {
		t.Fatalf("missing room: %d", w.Code)
	}
	if w := do(h, "GET", "/admin/api/logic?space=/plaza", local, "", nil); w.Code != http.StatusBadRequest {
		t.Fatalf("no instance: %d", w.Code)
	}
	// Private variables: never for a visitor from elsewhere without the token.
	if w := do(h, "GET", "/admin/api/logic?space=/plaza&instance=1", remote, "", nil); w.Code != http.StatusForbidden {
		t.Fatalf("remote: %d", w.Code)
	}
}
