package main

import (
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/admin"
	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/health"
	"github.com/josephlee222/webspace/server/internal/site"
	"github.com/josephlee222/webspace/server/internal/testspace"
)

// adminGET fetches an admin API path (the test server is local, so it is
// let in) and returns the status and the decoded body.
func adminGET(t *testing.T, srv *httptest.Server, path string) (int, any) {
	t.Helper()
	resp, err := http.Get(srv.URL + path)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	var v any
	if strings.HasPrefix(resp.Header.Get("Content-Type"), "application/json") {
		if err := json.Unmarshal(raw, &v); err != nil {
			t.Fatalf("GET %s: %v in %s", path, err, raw)
		}
	}
	return resp.StatusCode, v
}

func adminPOST(t *testing.T, srv *httptest.Server, path string, body any) map[string]any {
	t.Helper()
	raw, _ := json.Marshal(body)
	req, _ := http.NewRequest(http.MethodPost, srv.URL+path, bytes.NewReader(raw))
	req.Header.Set(admin.CSRFHeader, "1")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var out map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&out)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("POST %s: %d %v", path, resp.StatusCode, out)
	}
	return out
}

// findNull returns the JSON path of the first null in v, or "".
func findNull(v any, at string) string {
	switch x := v.(type) {
	case nil:
		return at
	case map[string]any:
		for k, e := range x {
			if p := findNull(e, at+"."+k); p != "" {
				return p
			}
		}
	case []any:
		for _, e := range x {
			if p := findNull(e, at+"[]"); p != "" {
				return p
			}
		}
	}
	return ""
}

func storeOptions(dir string) handlerOptions {
	return handlerOptions{
		Realtime: config.Realtime{MaxConnsPerIP: 3},
		Store:    config.Store{Path: filepath.Join(dir, "logic.db")},
	}
}

// Every admin API answer on a server with nothing in it lists [] where a
// list is empty, never null: the admin page's .filter and .map broke on
// null and stopped every section from loading (0.4.0 R1).
func TestAdminAnswersHaveNoNullLists(t *testing.T) {
	srv := startServerWith(t, storeOptions(t.TempDir()))
	paths := []string{
		"/admin/api/status", "/admin/api/rooms", "/admin/api/bans", "/admin/api/roles", "/admin/api/mutes",
		"/admin/api/reports", "/admin/api/saved", "/admin/api/saved/players?space=/plaza",
		"/admin/api/saved/players?space=/plaza&q=nobody",
	}
	for _, p := range paths {
		code, v := adminGET(t, srv, p)
		if code != http.StatusOK {
			t.Errorf("GET %s: %d", p, code)
			continue
		}
		if v == nil {
			t.Errorf("GET %s: null body", p)
		} else if at := findNull(v, "$"); at != "" {
			t.Errorf("GET %s: null at %s", p, at)
		}
	}
	if code, v := adminGET(t, srv, health.Path); code != http.StatusOK || findNull(v, "$") != "" {
		t.Errorf("health on an empty server: %d %v", code, v)
	}
}

// A ban, a granted role and a mute set on the admin page outlast a restart
// when wsd has a [store] (0.4.0 R.2-R.3).
func TestModerationOutlastsARestart(t *testing.T) {
	data, state := t.TempDir(), t.TempDir()
	testspace.Space(t, data, "plaza", "Plaza")
	priv := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{7}, 32))
	key := base64.RawURLEncoding.EncodeToString(priv.Public().(ed25519.PublicKey))
	start := func() (*httptest.Server, func()) {
		log := slog.New(slog.DiscardHandler)
		h, err := site.New(log, "", data)
		if err != nil {
			t.Fatal(err)
		}
		handler, rooms, err := newHandler(log, h, storeOptions(state))
		if err != nil {
			t.Fatal(err)
		}
		srv := httptest.NewServer(handler)
		return srv, func() { rooms.Close(); srv.Close() }
	}

	srv, stop := start()
	if out := adminPOST(t, srv, "/admin/api/ban", admin.BanRequest{Key: key, Reason: "spam"}); out["warning"] != nil {
		t.Fatalf("ban not saved: %v", out)
	}
	adminPOST(t, srv, "/admin/api/role", admin.RoleRequest{Key: key, Role: "moderator"})
	adminPOST(t, srv, "/admin/api/mute", admin.MuteRequest{Space: "/plaza", Key: key, Minutes: 60})
	stop()

	srv, stop = start()
	defer stop()
	_, bans := adminGET(t, srv, "/admin/api/bans")
	if list, _ := bans.([]any); len(list) != 1 || list[0].(map[string]any)["reason"] != "spam" {
		t.Fatalf("bans after restart: %v", bans)
	}
	_, roles := adminGET(t, srv, "/admin/api/roles")
	if list, _ := roles.([]any); len(list) != 1 || list[0].(map[string]any)["source"] != "granted" {
		t.Fatalf("roles after restart: %v", roles)
	}
	_, mutes := adminGET(t, srv, "/admin/api/mutes")
	if list, _ := mutes.([]any); len(list) != 1 {
		t.Fatalf("mutes after restart: %v", mutes)
	}
	// The app's role list includes the granted moderator.
	resp, err := http.Get(srv.URL + "/api/roles")
	if err != nil {
		t.Fatal(err)
	}
	var r map[string][]string
	_ = json.NewDecoder(resp.Body).Decode(&r)
	resp.Body.Close()
	if len(r["moderator"]) != 1 || r["moderator"][0] != key {
		t.Fatalf("/api/roles = %v", r)
	}
	// The ban is checked at sign-in too.
	if code := signIn(t, srv, priv); code == http.StatusOK {
		t.Fatal("banned key signed in")
	}
}

// signIn runs the session challenge for priv's key at /plaza and returns
// the verify answer's status.
func signIn(t *testing.T, srv *httptest.Server, priv ed25519.PrivateKey) int {
	t.Helper()
	key := base64.RawURLEncoding.EncodeToString(priv.Public().(ed25519.PublicKey))
	post := func(path string, body any) (int, map[string]any) {
		raw, _ := json.Marshal(body)
		resp, err := http.Post(srv.URL+path, "application/json", bytes.NewReader(raw))
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		var out map[string]any
		_ = json.NewDecoder(resp.Body).Decode(&out)
		return resp.StatusCode, out
	}
	code, ch := post("/api/session", map[string]string{"space": "/plaza", "key": key})
	if code != http.StatusOK {
		return code
	}
	host := strings.TrimPrefix(srv.URL, "http://")
	sig := ed25519.Sign(priv, auth.SignedMessage(host, "/plaza", ch["nonce"].(string)))
	code, _ = post("/api/session/verify", map[string]string{
		"nonce": ch["nonce"].(string), "signature": base64.RawURLEncoding.EncodeToString(sig),
	})
	return code
}

// `wsd health` is the image's HEALTHCHECK: exit 0 for a healthy wsd, 1 for
// one that answers 503 or none at all.
func TestHealthCommand(t *testing.T) {
	srv := startServerWith(t, storeOptions(t.TempDir()))
	var out, errb bytes.Buffer
	if code := run([]string{"health", "--url", srv.URL + health.Path}, &out, &errb); code != 0 {
		t.Fatalf("healthy: exit %d %s %s", code, out.String(), errb.String())
	}
	if !strings.Contains(out.String(), `"ok":true`) {
		t.Fatalf("answer %s", out.String())
	}
	if code := run([]string{"health", "--url", "http://127.0.0.1:1/healthz"}, &out, &errb); code != 1 {
		t.Fatalf("nothing listening: exit %d", code)
	}
}
