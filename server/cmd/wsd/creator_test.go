package main

import (
	"archive/zip"
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/creator"
	"github.com/josephlee222/webspace/server/internal/pieces"
	"github.com/josephlee222/webspace/server/internal/pyjson"
	"github.com/josephlee222/webspace/server/internal/voxfile"
)

// sourceZip is a zipped voxel space folder: a ground and a lamp piece.
func sourceZip(t *testing.T) []byte {
	t.Helper()
	lib, err := pieces.Default()
	if err != nil {
		t.Fatal(err)
	}
	w := &voxfile.World{Size: [3]int{64, 64, 1}, Corner: [3]int{-32, -32, -1}, Cells: bytes.Repeat([]byte{1}, 64*64)}
	w.Palette[0] = [4]uint8{92, 154, 72, 255}
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for name, b := range map[string][]byte{
		"garden/voxspace.json":     append(pyjson.Indent(lib.ExampleDoc("lamp"), 2), '\n'),
		"garden/voxels/ground.vox": voxfile.Write(w),
	} {
		f, _ := zw.Create(name)
		f.Write(b)
	}
	zw.Close()
	return buf.Bytes()
}

type creatorClient struct {
	t   *testing.T
	srv string
	tok string
}

func (c *creatorClient) do(method, path string, body []byte, hdr map[string]string) (int, []byte) {
	c.t.Helper()
	req, _ := http.NewRequest(method, c.srv+path, bytes.NewReader(body))
	for k, v := range hdr {
		req.Header.Set(k, v)
	}
	if c.tok != "" && req.Header.Get("Authorization") == "" {
		req.Header.Set("Authorization", "Bearer "+c.tok)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		c.t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, b
}

func (c *creatorClient) want(status int, method, path string, body any, out any) {
	c.t.Helper()
	var raw []byte
	switch b := body.(type) {
	case nil:
	case []byte:
		raw = b
	default:
		raw, _ = json.Marshal(b)
	}
	hdr := map[string]string{creator.WriteHeader: "1", "X-WSD-Admin": "1"}
	got, b := c.do(method, path, raw, hdr)
	if got != status {
		c.t.Fatalf("%s %s: %d %s, want %d", method, path, got, b, status)
	}
	if out != nil {
		if err := json.Unmarshal(b, out); err != nil {
			c.t.Fatalf("%s %s: %v %s", method, path, err, b)
		}
	}
}

func creatorSignIn(t *testing.T, srv string, k ed25519.PrivateKey) string {
	key := base64.RawURLEncoding.EncodeToString(k.Public().(ed25519.PublicKey))
	ch := postJSON(t, srv+"/api/create/session", map[string]string{"key": key})
	nonce := ch["nonce"].(string)
	host := strings.TrimPrefix(srv, "http://")
	sig := ed25519.Sign(k, creator.SignedMessage(host, nonce))
	v := postJSON(t, srv+"/api/create/session/verify", map[string]string{"nonce": nonce,
		"signature": base64.RawURLEncoding.EncodeToString(sig)})
	return v["token"].(string)
}

// joinStatus asks for a room session in space with key and reports the
// verify answer's status and error code.
func joinStatus(t *testing.T, srv, space string, k ed25519.PrivateKey) (int, string) {
	key := base64.RawURLEncoding.EncodeToString(k.Public().(ed25519.PublicKey))
	ch := postJSON(t, srv+"/api/session", map[string]string{"space": space, "key": key})
	nonce := ch["nonce"].(string)
	sig := ed25519.Sign(k, auth.SignedMessage(strings.TrimPrefix(srv, "http://"), space, nonce))
	raw, _ := json.Marshal(map[string]string{"nonce": nonce, "signature": base64.RawURLEncoding.EncodeToString(sig)})
	resp, err := http.Post(srv+"/api/session/verify", "application/json", bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var out map[string]any
	json.NewDecoder(resp.Body).Decode(&out)
	code, _ := out["error"].(string)
	return resp.StatusCode, code
}

func TestCreatorEndToEnd(t *testing.T) {
	srv := startServerWith(t, handlerOptions{
		Realtime: config.Realtime{MaxConnsPerIP: 8},
		Creator: config.Creator{Enabled: true, Dir: t.TempDir(), Prefix: "/", SpacesPerCreator: 5, SourceMB: 8,
			RevisionsKept: 3, BuildsPerHour: 20},
		Builder: creator.InProcess,
	})
	admin := &creatorClient{t: t, srv: srv.URL}

	// The admin page: settings by name, an invite with its QR code, and a
	// refusal as 400 (the page reads 403 as signed out).
	var st struct {
		Enabled  bool
		Settings map[string]any
	}
	admin.want(200, "GET", "/admin/api/creator", nil, &st)
	if !st.Enabled || st.Settings["spaces_per_creator"] != 5.0 || st.Settings["prefix"] != "/" {
		t.Fatalf("%+v", st)
	}
	admin.want(400, "POST", "/admin/api/creator/new", map[string]string{"path": "/Bad Path", "title": "x"}, nil)
	admin.want(409, "POST", "/admin/api/creator/new", map[string]string{"path": "/plaza", "title": "x"}, nil)
	var inv struct{ Link, QR string }
	admin.want(200, "POST", "/admin/api/creator/invite", map[string]int{"uses": 1, "days": 7}, &inv)
	if !strings.HasPrefix(inv.QR, "data:image/png;base64,") || !strings.Contains(inv.Link, creator.InvitePath) {
		t.Fatalf("%+v", inv)
	}
	code := inv.Link[strings.LastIndex(inv.Link, "/")+1:]

	// A person redeems it in the app and makes a space.
	_, ada, _ := ed25519.GenerateKey(nil)
	_, bo, _ := ed25519.GenerateKey(nil)
	app := &creatorClient{t: t, srv: srv.URL, tok: creatorSignIn(t, srv.URL, ada)}
	app.want(200, "POST", "/api/create/invite/redeem", map[string]string{"code": code}, nil)
	var sp creator.SpaceView
	app.want(201, "POST", "/api/create/spaces", map[string]string{"path": "/garden", "title": "Garden"}, &sp)
	app.want(200, "PUT", "/api/create/spaces/"+sp.ID+"/zip", sourceZip(t), nil)
	var rep creator.Report
	app.want(200, "POST", "/api/create/spaces/"+sp.ID+"/draft", nil, &rep)
	if !rep.OK {
		t.Fatalf("%+v", rep)
	}

	// The draft is for its editors only: files and rooms.
	if got, _ := admin.do("GET", "/garden~draft/space.json", nil, nil); got != http.StatusForbidden {
		t.Fatalf("draft without a token: %d", got)
	}
	got, _ := app.do("GET", "/garden~draft/space.json", nil, nil)
	if got != http.StatusOK {
		t.Fatalf("draft for its creator: %d", got)
	}
	if got, _ := app.do("GET", "/garden~draft/scene.glb?"+creator.DraftTokenQuery+"="+app.tok, nil,
		map[string]string{"Authorization": "none"}); got != http.StatusOK {
		t.Fatalf("draft by query token: %d", got)
	}
	if status, code := joinStatus(t, srv.URL, "/garden~draft", bo); status != http.StatusForbidden || code != auth.CodeNotAllowed {
		t.Fatalf("a stranger joined the draft: %d %s", status, code)
	}
	if status, _ := joinStatus(t, srv.URL, "/garden~draft", ada); status != http.StatusOK {
		t.Fatalf("the creator could not join the draft: %d", status)
	}
	// The draft is not listed anywhere.
	if _, b := admin.do("GET", "/api/spaces", nil, nil); strings.Contains(string(b), "~draft") {
		t.Fatalf("draft listed: %s", b)
	}

	// Publish: served to everyone at its path; the draft is gone.
	app.want(200, "POST", "/api/create/spaces/"+sp.ID+"/publish", map[string]int{"base": 0}, nil)
	if got, _ := admin.do("GET", "/garden/space.json", nil, nil); got != http.StatusOK {
		t.Fatalf("published space: %d", got)
	}
	if got, _ := app.do("GET", "/garden~draft/space.json", nil, nil); got != http.StatusNotFound {
		t.Fatalf("draft after publish: %d", got)
	}
	if status, _ := joinStatus(t, srv.URL, "/garden", bo); status != http.StatusOK {
		t.Fatalf("a visitor could not join: %d", status)
	}

	// The admin page sees it and deletes it.
	var state struct{ Spaces []creator.SpaceView }
	admin.want(200, "GET", "/admin/api/creator", nil, &state)
	if len(state.Spaces) != 1 || state.Spaces[0].Live != 1 {
		t.Fatalf("%+v", state.Spaces)
	}
	admin.want(200, "POST", "/admin/api/creator/delete", map[string]string{"id": sp.ID}, nil)
	if got, _ := admin.do("GET", "/garden/space.json", nil, nil); got != http.StatusNotFound {
		t.Fatalf("deleted space: %d", got)
	}
}
