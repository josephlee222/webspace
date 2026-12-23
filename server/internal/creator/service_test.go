package creator

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/pieces"
	"github.com/josephlee222/webspace/server/internal/pyjson"
	"github.com/josephlee222/webspace/server/internal/voxbuild"
	"github.com/josephlee222/webspace/server/internal/voxfile"
)

// TestMain lets ExecBuilder run this test binary as its child process.
func TestMain(m *testing.M) {
	if len(os.Args) == 4 && os.Args[1] == "creator-build" {
		json.NewEncoder(os.Stdout).Encode(BuildInto(os.Args[2], os.Args[3]))
		os.Exit(0)
	}
	os.Exit(m.Run())
}

// source is a small voxel space source: a ground and one piece's example.
func source(t testing.TB, kind string) map[string][]byte {
	t.Helper()
	lib, err := pieces.Default()
	if err != nil {
		t.Fatal(err)
	}
	w := &voxfile.World{Size: [3]int{64, 64, 1}, Corner: [3]int{-32, -32, -1}, Cells: bytes.Repeat([]byte{1}, 64*64)}
	w.Palette[0] = [4]uint8{92, 154, 72, 255}
	return map[string][]byte{
		"voxspace.json":     append(pyjson.Indent(lib.ExampleDoc(kind), 2), '\n'),
		"voxels/ground.vox": voxfile.Write(w),
	}
}

func TestUploadedDistrictsAreRefused(t *testing.T) {
	src := filepath.Join("..", "voxbuild", "testdata", "districts")
	rep := BuildInto(src, t.TempDir())
	if rep.OK || len(rep.Problems) != 1 || !strings.Contains(rep.Problems[0], "leave out districts") {
		t.Fatalf("report %+v", rep)
	}
}

type harness struct {
	t       *testing.T
	svc     *Service
	srv     *httptest.Server
	owner   ed25519.PrivateKey
	changed int
	updated []string
	now     time.Time
	mu      sync.Mutex
}

func keyText(k ed25519.PrivateKey) string {
	return base64.RawURLEncoding.EncodeToString(k.Public().(ed25519.PublicKey))
}

func newKey(t testing.TB) ed25519.PrivateKey {
	_, k, err := ed25519.GenerateKey(nil)
	if err != nil {
		t.Fatal(err)
	}
	return k
}

func newHarness(t *testing.T, edit func(*Config)) *harness {
	h := &harness{t: t, owner: newKey(t), now: time.Date(2026, 12, 20, 12, 0, 0, 0, time.UTC)}
	sessions := auth.New(slog.New(slog.DiscardHandler), auth.RulesFunc(func(string) (config.Space, bool) {
		return config.Space{}, false
	}))
	cfg := Config{
		Settings: config.Creator{Enabled: true, Dir: t.TempDir(), Prefix: "/", SpacesPerCreator: 2, SourceMB: 4,
			RevisionsKept: 2, BuildsPerHour: 20},
		Sessions: sessions,
		Owner:    func(k string) bool { return k == keyText(h.owner) },
		Taken:    func(p string) bool { return p == "/plaza" },
		Changed: func() {
			h.mu.Lock()
			h.changed++
			h.mu.Unlock()
			h.svc.Resolved()
			h.svc.Reloaded()
		},
		SpaceUpdated: func(p string) {
			h.mu.Lock()
			h.updated = append(h.updated, p)
			h.mu.Unlock()
		},
		Now: func() time.Time { return h.now },
	}
	if edit != nil {
		edit(&cfg)
	}
	svc, err := New(cfg)
	if err != nil {
		t.Fatal(err)
	}
	h.svc = svc
	mux := http.NewServeMux()
	svc.Register(mux)
	h.srv = httptest.NewServer(mux)
	t.Cleanup(h.srv.Close)
	svc.Resolved()
	return h
}

// token signs in with key through the API.
func (h *harness) token(k ed25519.PrivateKey) string {
	var ch struct{ Nonce string }
	h.call("", "POST", "/session", map[string]string{"key": keyText(k)}, 200, &ch)
	host := strings.TrimPrefix(h.srv.URL, "http://")
	sig := ed25519.Sign(k, SignedMessage(host, ch.Nonce))
	var v struct{ Token string }
	h.call("", "POST", "/session/verify", map[string]string{"nonce": ch.Nonce,
		"signature": base64.RawURLEncoding.EncodeToString(sig)}, 200, &v)
	return v.Token
}

// call sends a JSON (or raw []byte) body and checks the status.
func (h *harness) call(tok, method, path string, body any, want int, out any) {
	h.t.Helper()
	var rd io.Reader
	switch b := body.(type) {
	case nil:
	case []byte:
		rd = bytes.NewReader(b)
	default:
		j, _ := json.Marshal(b)
		rd = bytes.NewReader(j)
	}
	req, _ := http.NewRequest(method, h.srv.URL+APIPrefix+path, rd)
	if tok != "" {
		req.Header.Set("Authorization", "Bearer "+tok)
	}
	req.Header.Set(WriteHeader, "1")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != want {
		h.t.Fatalf("%s %s: %d %s, want %d", method, path, resp.StatusCode, data, want)
	}
	if out != nil {
		if err := json.Unmarshal(data, out); err != nil {
			h.t.Fatalf("%s %s: %v: %s", method, path, err, data)
		}
	}
}

// upload sends a source the way the app does: manifest, missing files,
// manifest again.
func (h *harness) upload(tok, id string, files map[string][]byte) {
	h.t.Helper()
	var list []File
	for p, b := range files {
		list = append(list, File{Path: p, SHA: sha(b), Size: int64(len(b))})
	}
	byHash := map[string][]byte{}
	for _, b := range files {
		byHash[sha(b)] = b
	}
	var r struct{ Missing []string }
	h.call(tok, "PUT", "/spaces/"+id+"/files", map[string]any{"files": list}, 200, &r)
	for _, s := range r.Missing {
		h.call(tok, "PUT", "/spaces/"+id+"/blobs/"+s, byHash[s], 204, nil)
	}
	h.call(tok, "PUT", "/spaces/"+id+"/files", map[string]any{"files": list}, 200, &r)
	if len(r.Missing) != 0 {
		h.t.Fatalf("still missing %v", r.Missing)
	}
}

func (h *harness) served() []string {
	var out []string
	for _, r := range h.svc.Resolved() {
		out = append(out, r.Path+" "+filepath.Base(r.Root)+" "+r.Auth)
	}
	sort.Strings(out)
	return out
}

func TestCreatorFlow(t *testing.T) {
	h := newHarness(t, nil)
	ada := newKey(t)
	tok := h.token(ada)

	// Not a creator yet: an invite makes one.
	var me struct {
		Role      string
		CanCreate bool `json:"can_create"`
		Voxspace  int
	}
	h.call(tok, "GET", "/me", nil, 200, &me)
	if me.Role != "" || me.CanCreate || me.Voxspace != voxbuild.Version {
		t.Fatalf("%+v", me)
	}
	h.call(tok, "POST", "/spaces", map[string]string{"path": "/garden", "title": "Garden"}, 403, nil)
	_, code, err := h.svc.MakeInvite("test", 1, 7)
	if err != nil {
		t.Fatal(err)
	}
	h.call(tok, "POST", "/invite/redeem", map[string]string{"code": "nope"}, 404, nil)
	h.call(tok, "POST", "/invite/redeem", map[string]string{"code": code}, 200, nil)
	h.call(h.token(newKey(t)), "POST", "/invite/redeem", map[string]string{"code": code}, 404, nil) // one use
	h.call(tok, "GET", "/me", nil, 200, &me)
	if me.Role != "creator" || !me.CanCreate {
		t.Fatalf("%+v", me)
	}

	// Addresses: free, lower case, not taken.
	for _, p := range []string{"/plaza", "/Garden", "/api/x", "/a/b/c/d", "/-x"} {
		h.call(tok, "POST", "/spaces", map[string]string{"path": p, "title": "x"}, map[bool]int{true: 409, false: 403}[p == "/plaza"], nil)
	}
	var sp SpaceView
	h.call(tok, "POST", "/spaces", map[string]string{"path": "/garden", "title": "  My garden  "}, 201, &sp)
	if sp.Path != "/garden" || sp.Title != "My garden" || sp.Live != 0 || !sp.Can.Publish {
		t.Fatalf("%+v", sp)
	}
	h.call(tok, "POST", "/spaces", map[string]string{"path": "/garden", "title": "x"}, 409, nil)
	id := "/spaces/" + sp.ID

	// Nothing to build or publish yet.
	h.call(tok, "POST", id+"/draft", nil, 409, nil)
	h.call(tok, "POST", id+"/publish", map[string]int{"base": 0}, 409, nil)

	// A blob nobody asked for is refused.
	h.call(tok, "PUT", id+"/blobs/"+sha([]byte("x")), []byte("x"), 409, nil)
	src := source(t, "sign_board")
	h.upload(tok, sp.ID, src)
	var rep Report
	h.call(tok, "POST", id+"/draft", nil, 200, &rep)
	if !rep.OK || len(rep.Budgets) == 0 {
		t.Fatalf("draft: %+v", rep)
	}
	if got := h.served(); !slices.Equal(got, []string{"/garden~draft draft editors"}) {
		t.Fatalf("served %v", got)
	}

	// Only editors pass the draft's gate; others get nothing.
	draft := h.svc.Resolved()[0]
	req := httptest.NewRequest("GET", h.srv.URL+"/garden~draft/space.json", nil)
	req.Host = strings.TrimPrefix(h.srv.URL, "http://")
	if draft.Gate(req) {
		t.Fatal("gate open without a token")
	}
	req.Header.Set("Authorization", "Bearer "+tok)
	if !draft.Gate(req) || !draft.Editors(keyText(ada)) || draft.Editors(keyText(newKey(t))) {
		t.Fatal("gate or editors wrong")
	}
	if !h.svc.IsDraft("/garden~draft") || h.svc.IsDraft("/garden") {
		t.Fatal("IsDraft")
	}

	// Publish, then a stale publish is a conflict.
	var rev Revision
	h.call(tok, "POST", id+"/publish", map[string]int{"base": 0}, 200, &rev)
	if rev.N != 1 {
		t.Fatalf("%+v", rev)
	}
	if got := h.served(); !slices.Equal(got, []string{"/garden 1 open"}) {
		t.Fatalf("served %v", got)
	}
	h.call(tok, "POST", id+"/draft", nil, 200, &rep)
	h.call(tok, "POST", id+"/publish", map[string]int{"base": 0}, 409, nil)
	h.call(tok, "POST", id+"/publish", map[string]int{"base": 1}, 200, &rev)
	h.call(tok, "POST", id+"/draft", nil, 200, &rep)
	h.call(tok, "POST", id+"/publish", map[string]int{"base": 2}, 200, &rev)
	h.call(tok, "GET", id, nil, 200, &sp)
	if sp.Live != 3 || len(sp.Revisions) != 2 || sp.Revisions[0].N != 2 { // revisions_kept = 2
		t.Fatalf("%+v", sp)
	}
	if _, err := os.Stat(filepath.Join(h.svc.store.spaceDir(sp.ID), revDir, "1")); !os.IsNotExist(err) {
		t.Fatal("revision 1's folder was kept")
	}
	if !slices.Contains(h.updated, "/garden") {
		t.Fatalf("rooms not told: %v", h.updated)
	}

	// Roll back, download a revision's source.
	h.call(tok, "POST", id+"/rollback", map[string]int{"revision": 1}, 404, nil)
	h.call(tok, "POST", id+"/rollback", map[string]int{"revision": 2}, 204, nil)
	if got := h.served(); !slices.Equal(got, []string{"/garden 2 open"}) {
		t.Fatalf("served %v", got)
	}
	req, _ = http.NewRequest("GET", h.srv.URL+APIPrefix+id+"/source.zip?revision=2", nil)
	req.Header.Set("Authorization", "Bearer "+tok)
	resp, err := http.DefaultClient.Do(req)
	if err != nil || resp.StatusCode != 200 {
		t.Fatalf("source.zip: %v %v", err, resp)
	}
	zipped, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	m, err := ReadZip(zipped, 1<<22, func(string, []byte) error { return nil })
	if err != nil || len(m) != len(src) {
		t.Fatalf("source.zip: %v %d", err, len(m))
	}

	// Editors: may publish, not delete; strangers see nothing.
	bo := newKey(t)
	botok := h.token(bo)
	h.call(botok, "GET", id, nil, 404, nil)
	h.call(tok, "PUT", id+"/editors", map[string][]string{"editors": {keyText(bo)}}, 204, nil)
	h.call(botok, "GET", id, nil, 200, &sp)
	if sp.Can.Delete || !sp.Can.Publish {
		t.Fatalf("editor can %+v", sp.Can)
	}
	h.call(botok, "DELETE", id, nil, 403, nil)
	h.call(botok, "PUT", id+"/editors", map[string][]string{"editors": {}}, 403, nil)

	// Delete keeps the folder 7 days; owners restore; then it is purged.
	h.call(tok, "DELETE", id, nil, 204, nil)
	if got := h.served(); len(got) != 0 {
		t.Fatalf("served %v", got)
	}
	h.call(tok, "GET", id, nil, 404, nil)
	if err := h.svc.Restore(Actor{Admin: true}, sp.ID); err != nil {
		t.Fatal(err)
	}
	h.call(tok, "DELETE", id, nil, 204, nil)
	h.now = h.now.Add(DeleteKeep + time.Hour)
	h.svc.Purge()
	if _, err := os.Stat(h.svc.store.spaceDir(sp.ID)); !os.IsNotExist(err) {
		t.Fatal("deleted space not purged")
	}
}

func TestCreatorLimitsAndChecks(t *testing.T) {
	h := newHarness(t, func(c *Config) { c.Settings.BuildsPerHour = 1 })
	ada := newKey(t)
	if err := h.svc.AddCreator(keyText(ada)); err != nil {
		t.Fatal(err)
	}
	tok := h.token(ada)

	// Writes need the header; tokens are for this host only; room tokens
	// are not creator tokens.
	req, _ := http.NewRequest("POST", h.srv.URL+APIPrefix+"/spaces", strings.NewReader(`{}`))
	req.Header.Set("Authorization", "Bearer "+tok)
	resp, _ := http.DefaultClient.Do(req)
	if resp.StatusCode != 403 {
		t.Fatalf("no header: %d", resp.StatusCode)
	}
	resp.Body.Close()
	other, _ := h.svc.cfg.Sessions.Issue(keyText(ada), Scope, "elsewhere.example")
	h.call(other, "GET", "/me", nil, 401, nil)
	room, _ := h.svc.cfg.Sessions.Issue(keyText(ada), "/plaza", strings.TrimPrefix(h.srv.URL, "http://"))
	h.call(room, "GET", "/me", nil, 401, nil)

	// spaces_per_creator = 2; owners have no limit.
	var a, b SpaceView
	h.call(tok, "POST", "/spaces", map[string]string{"path": "/a", "title": "A"}, 201, &a)
	h.call(tok, "POST", "/spaces", map[string]string{"path": "/b", "title": "B"}, 201, &b)
	h.call(tok, "POST", "/spaces", map[string]string{"path": "/c", "title": "C"}, 429, nil)
	owner := h.token(h.owner)
	for i := range 3 {
		h.call(owner, "POST", "/spaces", map[string]string{"path": fmt.Sprintf("/o%d", i), "title": "O"}, 201, nil)
	}

	// A broken source: the report says why, and no draft is served.
	files := source(t, "sign_board")
	files["voxspace.json"] = []byte(`{"format": "webspace-voxspace", "version": 9}`)
	h.upload(tok, a.ID, files)
	var rep Report
	h.call(tok, "POST", "/spaces/"+a.ID+"/draft", nil, 200, &rep)
	if rep.OK || len(rep.Problems) == 0 {
		t.Fatalf("%+v", rep)
	}
	h.call(tok, "POST", "/spaces/"+a.ID+"/publish", map[string]int{"base": 0}, 409, nil)
	// builds_per_hour = 1.
	h.call(tok, "POST", "/spaces/"+a.ID+"/draft", nil, 429, nil)

	// Sources over source_mb are refused before any upload.
	big := []File{{Path: "voxspace.json", SHA: sha([]byte("x")), Size: 5 << 20}}
	h.call(tok, "PUT", "/spaces/"+b.ID+"/files", map[string]any{"files": big}, 403, nil)

	// Revoking takes the creator's spaces offline.
	n, err := h.svc.Revoke(keyText(ada))
	if err != nil || n != 2 {
		t.Fatalf("revoke: %d %v", n, err)
	}
	h.call(tok, "GET", "/me", nil, 200, nil)
	if h.svc.Role(keyText(ada)) != "" {
		t.Fatal("still a creator")
	}
}

func TestInvites(t *testing.T) {
	h := newHarness(t, nil)
	if _, _, err := h.svc.MakeInvite("t", 1, 31); err == nil {
		t.Fatal("31 days accepted")
	}
	inv, code, err := h.svc.MakeInvite("t", 0, 1)
	if err != nil {
		t.Fatal(err)
	}
	for range 3 {
		if err := h.svc.Redeem(keyText(newKey(t)), code); err != nil {
			t.Fatal(err) // any number of uses
		}
	}
	_, open, _ := h.svc.List()
	if len(open) != 1 || open[0].Hash != "" || open[0].Used != 3 {
		t.Fatalf("%+v", open)
	}
	h.now = h.now.Add(25 * time.Hour)
	if err := h.svc.Redeem(keyText(newKey(t)), code); err == nil {
		t.Fatal("expired invite worked")
	}
	if err := h.svc.DeleteInvite(inv.ID); err != nil {
		t.Fatal(err)
	}
	creators, _, _ := h.svc.List()
	if len(creators) != 3 {
		t.Fatalf("%+v", creators)
	}
	raw, _ := os.ReadFile(filepath.Join(h.svc.store.Dir, creatorsFile))
	if bytes.Contains(raw, []byte(code)) {
		t.Fatal("the invite code is stored")
	}
}

func TestZipUploadAndExecBuilder(t *testing.T) {
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	h := newHarness(t, func(c *Config) { c.Builder = ExecBuilder{Path: exe} })
	m, err := h.svc.Create(Actor{Admin: true}, "/zipped", "Zipped")
	if err != nil {
		t.Fatal(err)
	}
	var entries []zipEntry
	for p, b := range source(t, "lamp") {
		entries = append(entries, zipEntry{"lamp/" + p, b, 0})
	}
	if _, err := h.svc.PutZip(Actor{Admin: true}, m.ID, makeZip(t, entries...)); err != nil {
		t.Fatal(err)
	}
	rep, err := h.svc.BuildDraft(context.Background(), Actor{Admin: true}, m.ID)
	if err != nil || !rep.OK {
		t.Fatalf("%+v %v", rep, err)
	}
	if m.Creator != "" {
		t.Fatal("a space the admin page made has a creator")
	}
	// A build that runs over its time is stopped and reported.
	slow := ExecBuilder{Path: exe, Timeout: time.Nanosecond}
	rep, err = slow.Build(context.Background(), t.TempDir(), filepath.Join(t.TempDir(), "out"))
	if err != nil || rep.OK || !strings.Contains(rep.Problems[0], "longer than") {
		t.Fatalf("%+v %v", rep, err)
	}
}
