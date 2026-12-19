package moderation

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/room"
)

func key(b byte) string {
	k := make([]byte, 32)
	for i := range k {
		k[i] = b
	}
	return base64.RawURLEncoding.EncodeToString(k)
}

var (
	me    = key(1)
	other = key(2)
)

// fakeAuth accepts "good-<key>" tokens for /plaza on example.test.
type fakeAuth struct{}

func (fakeAuth) VerifyWithGrace(tok string, grace time.Duration) (auth.Claims, error) {
	if grace != TokenGrace {
		return auth.Claims{}, auth.ErrExpiredToken
	}
	k, ok := strings.CutPrefix(tok, "good-")
	if !ok {
		return auth.Claims{}, auth.ErrBadToken
	}
	return auth.Claims{Key: k, Space: "/plaza", Host: "example.test"}, nil
}

type fakeRooms struct {
	modErr error
	got    []string
}

func (f *fakeRooms) Moderate(space, actor, target, action string) error {
	f.got = append(f.got, space+" "+action)
	return f.modErr
}

func (f *fakeRooms) ReportContext(space, reporter, target string) (room.ReportContext, error) {
	if reporter != me {
		return room.ReportContext{}, room.ErrNotInRoom
	}
	return room.ReportContext{Instance: 2, TargetName: "Pat", Chat: []room.ChatLine{{Key: target, Name: "Pat", Text: "rude"}}}, nil
}

func serve(t *testing.T, c Config) *http.ServeMux {
	t.Helper()
	c.Log = slog.New(slog.DiscardHandler)
	c.Auth = fakeAuth{}
	if c.Roles == nil {
		c.Roles = func() ([]string, []string) { return []string{me}, []string{} }
	}
	mux := http.NewServeMux()
	New(c).Register(mux)
	return mux
}

func call(mux *http.ServeMux, method, path, token, body string) (*httptest.ResponseRecorder, map[string]any) {
	r := httptest.NewRequest(method, "http://example.test"+path, strings.NewReader(body))
	if token != "" {
		r.Header.Set("Authorization", "Bearer "+token)
	}
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, r)
	var v map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &v)
	return w, v
}

func TestRolesArePublic(t *testing.T) {
	mux := serve(t, Config{Rooms: &fakeRooms{}})
	w, v := call(mux, "GET", RolesPath, "", "")
	if w.Code != 200 || len(v["owner"].([]any)) != 1 || v["moderator"] == nil {
		t.Fatalf("%d %v", w.Code, v)
	}
}

func TestModerate(t *testing.T) {
	rooms := &fakeRooms{}
	mux := serve(t, Config{Rooms: rooms})
	body := `{"action":"mute","key":"` + other + `"}`
	if w, _ := call(mux, "POST", ModeratePath, "", body); w.Code != 401 {
		t.Fatalf("no token %d", w.Code)
	}
	if w, _ := call(mux, "POST", ModeratePath, "good-"+me, `{"action":"mute","key":"nope"}`); w.Code != 400 {
		t.Fatalf("bad key %d", w.Code)
	}
	if w, _ := call(mux, "POST", ModeratePath, "good-"+me, body); w.Code != 200 || rooms.got[0] != "/plaza mute" {
		t.Fatalf("mute %d %v", w.Code, rooms.got)
	}
	for err, code := range map[error]int{room.ErrNotAllowed: 403, room.ErrBadAction: 400, room.ErrNoTarget: 404} {
		rooms.modErr = err
		if w, _ := call(mux, "POST", ModeratePath, "good-"+me, body); w.Code != code {
			t.Errorf("%v: %d", err, w.Code)
		}
	}
}

func TestReport(t *testing.T) {
	reports, err := NewReports(filepath.Join(t.TempDir(), "r", "reports.jsonl"))
	if err != nil {
		t.Fatal(err)
	}
	mux := serve(t, Config{Rooms: &fakeRooms{}, Reports: reports, PerHour: 2})
	good := `{"key":"` + other + `","reason":"harassment","note":" stop \u0007please "}`
	w, v := call(mux, "POST", ReportPath, "good-"+me, good)
	if w.Code != 200 || v["id"] == "" {
		t.Fatalf("%d %v", w.Code, v)
	}
	list := reports.List()
	if len(list) != 1 || list[0].TargetName != "Pat" || list[0].Instance != 2 || list[0].Note != "stop please" ||
		len(list[0].Chat) != 1 || list[0].Reporter != me {
		t.Fatalf("stored %+v", list)
	}
	for _, c := range []struct {
		token, body string
		code        int
	}{
		{"good-" + me, `{"key":"` + me + `","reason":"spam"}`, 400},    // yourself
		{"good-" + me, `{"key":"` + other + `","reason":"meh"}`, 400},  // unknown reason
		{"good-" + me, `{"key":"` + other + `","extra":1}`, 400},       // unknown field
		{"good-" + other, `{"key":"` + me + `","reason":"spam"}`, 404}, // not in a room
		{"", good, 401},
	} {
		if w, _ := call(mux, "POST", ReportPath, c.token, c.body); w.Code != c.code {
			t.Errorf("%s %s: %d", c.token, c.body, w.Code)
		}
	}
	call(mux, "POST", ReportPath, "good-"+me, good)
	if w, _ := call(mux, "POST", ReportPath, "good-"+me, good); w.Code != 429 || w.Header().Get("Retry-After") == "" {
		t.Fatalf("third report in an hour %d", w.Code)
	}

	again, err := NewReports(reports.file)
	if err != nil || len(again.List()) != 2 {
		t.Fatalf("reloaded %d %v", len(again.List()), err)
	}
	id := again.List()[0].ID
	if err := again.Resolve(id, true); err != nil || again.Open() != 1 {
		t.Fatalf("resolve %v open %d", err, again.Open())
	}
	if third, _ := NewReports(reports.file); !third.List()[0].Resolved {
		t.Fatal("resolved state not kept")
	}
	if err := again.Resolve("nope", true); !errors.Is(err, ErrNoReport) {
		t.Fatal(err)
	}
}

func TestReportsOff(t *testing.T) {
	mux := serve(t, Config{Rooms: &fakeRooms{}})
	if w, v := call(mux, "POST", ReportPath, "good-"+me, `{}`); w.Code != 404 || v["error"] != CodeOff {
		t.Fatalf("%d %v", w.Code, v)
	}
}

func TestReportsAreBounded(t *testing.T) {
	r, _ := NewReports(filepath.Join(t.TempDir(), "reports.jsonl"))
	for range MaxReports + 3 {
		r.Add(Report{Reason: "spam"})
	}
	if n := len(r.List()); n != MaxReports {
		t.Fatalf("kept %d", n)
	}
	again, _ := NewReports(r.file)
	if n := len(again.List()); n != MaxReports {
		t.Fatalf("file kept %d", n)
	}
}
