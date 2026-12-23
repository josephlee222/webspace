package creator

import (
	"bytes"
	"crypto/ed25519"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/space"
	"github.com/josephlee222/webspace/server/internal/voxbuild"
)

// publish makes a space at path from files as key k and publishes it.
func (h *harness) publish(k ed25519.PrivateKey, path, title string, files map[string][]byte) SpaceView {
	h.t.Helper()
	tok := h.token(k)
	var sp SpaceView
	h.call(tok, "POST", "/spaces", map[string]string{"path": path, "title": title}, 201, &sp)
	h.republish(tok, sp.ID, files)
	return sp
}

func (h *harness) republish(tok, id string, files map[string][]byte) {
	h.t.Helper()
	var sp SpaceView
	h.call(tok, "GET", "/spaces/"+id, nil, 200, &sp)
	h.upload(tok, id, files)
	var rep Report
	if h.call(tok, "POST", "/spaces/"+id+"/draft", nil, 200, &rep); !rep.OK {
		h.t.Fatalf("draft: %v", rep.Problems)
	}
	h.call(tok, "POST", "/spaces/"+id+"/publish", map[string]int{"base": sp.Live}, 200, nil)
}

// remix takes the published source of path (nil when the status isn't 200).
func (h *harness) remix(tok, path string, want int) map[string][]byte {
	h.t.Helper()
	req, _ := http.NewRequest("GET", h.srv.URL+APIPrefix+"/remix/source.zip?path="+path, nil)
	if tok != "" {
		req.Header.Set("Authorization", "Bearer "+tok)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != want {
		h.t.Fatalf("remix %s: %d %s, want %d", path, resp.StatusCode, data, want)
	}
	if want != 200 {
		return nil
	}
	blobs, out := map[string][]byte{}, map[string][]byte{}
	m, err := ReadZip(data, 1<<22, func(sha string, b []byte) error {
		blobs[sha] = b
		return nil
	})
	if err != nil {
		h.t.Fatal(err)
	}
	for _, f := range m {
		out[f.Path] = blobs[f.SHA]
	}
	return out
}

func (h *harness) info(tok, path string) RemixView {
	h.t.Helper()
	var v RemixView
	h.call(tok, "GET", "/remix?path="+path, nil, 200, &v)
	return v
}

func ask(path, name, message string) map[string]string {
	return map[string]string{"path": path, "name": name, "message": message}
}

func remixHarness(t *testing.T, edit func(*Config)) (h *harness, ada ed25519.PrivateKey) {
	ada = newKey(t)
	bo := newKey(t)
	h = newHarness(t, func(c *Config) {
		c.Settings.SpacesPerCreator = 10
		c.Settings.BuildsPerHour = 100
		c.Creators = func() []string { return []string{keyText(ada), keyText(bo)} }
		if edit != nil {
			edit(c)
		}
	})
	return h, ada
}

// TestNobodyGetsASourceUnlessAllowed: from nobody (the default) to people
// allowed to anyone and back, only the right people get the published source,
// and never the draft.
func TestNobodyGetsASourceUnlessAllowed(t *testing.T) {
	h, ada := remixHarness(t, nil)
	first := source(t, "sign_board")
	sp := h.publish(ada, "/garden", "Garden", first)
	atok, ben := h.token(ada), newKey(t)
	btok, ctok := h.token(ben), h.token(newKey(t))
	id := "/spaces/" + sp.ID

	// Out of the box nobody may, asking included, and it says so.
	if v := h.info("", "/garden"); v.Who != RemixNobody || v.State != "" || v.Title != "Sign board" || v.Revision != 1 || v.By != "" || v.At.IsZero() {
		t.Fatalf("%+v", v)
	}
	h.remix("", "/garden", 401)
	h.remix(btok, "/garden", 403)
	h.call(btok, "POST", "/remix/ask", ask("/garden", "Ben", "please"), 403, nil)

	// Only its maker (or an owner) chooses who.
	h.call(btok, "PUT", id+"/remix", map[string]string{"who": "anyone"}, 404, nil)
	h.call(atok, "PUT", id+"/remix", map[string]string{"who": "friends"}, 403, nil)
	h.call(atok, "PUT", id+"/remix", map[string]string{"who": "allowed", "name": " Ada\u202e\n "}, 204, nil)
	if v := h.info(btok, "/garden"); v.Who != RemixAllowed || v.State != "" || v.By != "Ada" {
		t.Fatalf("%+v", v)
	}
	h.remix(btok, "/garden", 403)

	// Asking twice keeps one request, the newest.
	h.call(btok, "POST", "/remix/ask", ask("/garden", "Ben", "please"), 204, nil)
	h.call(btok, "POST", "/remix/ask", ask("/garden", "Ben", strings.Repeat("é", 300)), 204, nil)
	h.call(ctok, "POST", "/remix/ask", ask("/garden", "", "me too"), 204, nil)
	if v := h.info(btok, "/garden"); v.State != "asked" {
		t.Fatalf("%+v", v)
	}
	h.remix(btok, "/garden", 403)
	h.call(atok, "GET", id, nil, 200, &sp)
	if len(sp.Remix.Asks) != 2 || !sp.Can.Remix || sp.Remix.Asks[0].Name != "Ben" ||
		len([]rune(sp.Remix.Asks[0].Message)) != contract.MaxRemixMessage {
		t.Fatalf("%+v", sp.Remix)
	}

	// An editor sees who may, not who asked, and can't answer; a stranger
	// doesn't even see the space.
	ed := newKey(t)
	etok := h.token(ed)
	h.call(atok, "PUT", id+"/editors", map[string][]string{"editors": {keyText(ed)}}, 204, nil)
	h.call(etok, "GET", id, nil, 200, &sp)
	if len(sp.Remix.Asks) != 0 || sp.Can.Remix || sp.Remix.Who != RemixAllowed {
		t.Fatalf("%+v", sp.Remix)
	}
	answer := func(allow bool) map[string]any { return map[string]any{"key": keyText(ben), "allow": allow} }
	h.call(etok, "POST", id+"/remix/answer", answer(true), 403, nil)
	h.call(btok, "POST", id+"/remix/answer", answer(true), 404, nil)

	// Allowed: the published source with a credit, though a newer draft waits.
	h.call(atok, "POST", id+"/remix/answer", answer(true), 204, nil)
	if v := h.info(btok, "/garden"); v.State != "may" {
		t.Fatalf("%+v", v)
	}
	newer := source(t, "lamp")
	newer["secret.json"] = []byte(`{"plans": "not out yet"}`)
	h.upload(atok, sp.ID, newer)
	h.call(atok, "POST", id+"/draft", nil, 200, nil)
	got := h.remix(btok, "/garden", 200)
	if len(got) != len(first) || got["secret.json"] != nil || !bytes.Equal(got["voxels/ground.vox"], first["voxels/ground.vox"]) {
		t.Fatalf("copied %d files of %d", len(got), len(first))
	}
	if doc := string(got["voxspace.json"]); !strings.Contains(doc, `"credits"`) || !strings.Contains(doc, "sign_board") {
		t.Fatalf("no credits, or the draft: %s", doc)
	}
	h.remix(ctok, "/garden", 403)
	h.remix(btok, "/garden~draft", 404)

	// Taken back; and closing stops new copies for the ones still allowed.
	h.call(atok, "POST", id+"/remix/answer", answer(false), 204, nil)
	h.remix(btok, "/garden", 403)
	h.call(atok, "POST", id+"/remix/answer", map[string]any{"key": keyText(newKey(t)), "allow": true}, 404, nil)
	h.call(atok, "PUT", id+"/remix", map[string]string{"who": "anyone"}, 204, nil)
	h.remix(btok, "/garden", 200)
	h.remix("", "/garden", 401)
	h.call(btok, "POST", "/remix/ask", ask("/garden", "Ben", "please"), 409, nil)
	h.call(atok, "PUT", id+"/remix", map[string]string{"who": "nobody"}, 204, nil)
	h.remix(btok, "/garden", 403)
	h.remix(etok, "/garden", 200) // an editor has the source anyway
	h.call(atok, "GET", id, nil, 200, &sp)
	if len(sp.Remix.Asks) != 0 {
		t.Fatalf("requests nobody will answer: %+v", sp.Remix.Asks)
	}

	// Offline, there is nothing to see or copy.
	h.call(atok, "PUT", id+"/remix", map[string]string{"who": "anyone"}, 204, nil)
	h.call(atok, "DELETE", id, nil, 204, nil)
	h.remix(btok, "/garden", 404)
	h.call(btok, "GET", "/remix?path=/garden", nil, 404, nil)
	h.call(btok, "GET", "/remix?path=/plaza", nil, 404, nil)
}

func TestNotNowWaitsAWeek(t *testing.T) {
	muted := ""
	h, ada := remixHarness(t, func(c *Config) { c.Muted = func(p, k string) bool { return p == "/garden" && k == muted } })
	sp := h.publish(ada, "/garden", "Garden", source(t, "sign_board"))
	h.publish(ada, "/unasked", "Unasked", source(t, "sign_board"))
	atok, ben := h.token(ada), newKey(t)
	btok := h.token(ben)
	id := "/spaces/" + sp.ID
	h.call(atok, "PUT", id+"/remix", map[string]string{"who": "allowed"}, 204, nil)

	muted = keyText(ben)
	h.call(btok, "POST", "/remix/ask", ask("/garden", "Ben", "rude"), 403, nil)
	muted = ""
	h.call(btok, "POST", "/remix/ask", ask("/garden", "Ben", ""), 204, nil)
	h.call(btok, "DELETE", "/remix/ask?path=/garden", nil, 204, nil)
	h.call(btok, "DELETE", "/remix/ask?path=/garden", nil, 204, nil) // nothing to take back
	if v := h.info(btok, "/garden"); v.State != "" {
		t.Fatalf("%+v", v)
	}
	h.call(btok, "POST", "/remix/ask", ask("/garden", "Ben", ""), 204, nil)
	h.call(atok, "POST", id+"/remix/answer", map[string]any{"key": keyText(ben), "allow": false}, 204, nil)
	v := h.info(btok, "/garden")
	if v.State != "later" || v.Again == nil || !v.Again.Equal(h.now.Add(askAgain)) {
		t.Fatalf("%+v", v)
	}
	h.call(btok, "POST", "/remix/ask", ask("/garden", "Ben", "why not"), 403, nil)
	h.now = h.now.Add(askAgain)
	if err := h.svc.AskRemix(keyText(ben), "/garden", "Ben", "now?"); err != nil {
		t.Fatal(err)
	}
}

func TestRequestsHaveLimits(t *testing.T) {
	h, ada := remixHarness(t, nil)
	sp := h.publish(ada, "/garden", "Garden", source(t, "sign_board"))
	if err := h.svc.SetRemix(Actor{Admin: true}, sp.ID, RemixAllowed, ""); err != nil {
		t.Fatal(err)
	}
	one := keyText(newKey(t))
	var last error
	for range asksPerHour {
		last = h.svc.AskRemix(one, "/garden", "x", "x")
	}
	if last == nil {
		t.Fatal("one person asks without end")
	}
	for range MaxAsks - 1 {
		if err := h.svc.AskRemix(keyText(newKey(t)), "/garden", "x", "x"); err != nil {
			t.Fatal(err)
		}
	}
	if err := h.svc.AskRemix(keyText(newKey(t)), "/garden", "x", "x"); err == nil {
		t.Fatal("the list grows without end")
	}
	// A broken file means nobody, never anyone.
	os.WriteFile(filepath.Join(h.svc.store.spaceDir(sp.ID), remixFile), []byte(`{"who": "every`), 0o644)
	if r := h.svc.store.Remix(sp.ID); r.Who != RemixNobody {
		t.Fatalf("%+v", r)
	}
}

// TestCreditsOfARemixOfARemix: the credits travel in the source and end up in
// each space.json, the newest first.
func TestCreditsOfARemixOfARemix(t *testing.T) {
	h, ada := remixHarness(t, nil)
	host := strings.TrimPrefix(h.srv.URL, "http://")
	files, k := source(t, "sign_board"), ada
	for i, name := range []string{"Ada", "", "Cy"} {
		path := "/remix-" + string(rune('a'+i))
		sp := h.publish(k, path, "x", files)
		h.call(h.token(k), "PUT", "/spaces/"+sp.ID+"/remix", map[string]string{"who": "anyone", "name": name}, 204, nil)
		files = h.remix(h.token(newKey(t)), path, 200)
	}
	src, out := t.TempDir(), t.TempDir()
	for p, b := range files {
		os.MkdirAll(filepath.Dir(filepath.Join(src, p)), 0o755)
		os.WriteFile(filepath.Join(src, p), b, 0o644)
	}
	if rep := BuildInto(src, out); !rep.OK {
		t.Fatal(rep.Problems)
	}
	v, err := space.Validate(out)
	if err != nil || !v.OK() {
		t.Fatal(err, v.Problems)
	}
	title := v.Manifest.Title
	want := []space.Credit{{Title: title, By: "Cy", Address: host + "/remix-c"}, {Title: title, Address: host + "/remix-b"},
		{Title: title, By: "Ada", Address: host + "/remix-a"}}
	if !slices.Equal(v.Manifest.Credits, want) {
		t.Fatalf("%+v", v.Manifest.Credits)
	}

	// A long line of remixes keeps the newest and the very first.
	doc := files[voxbuild.Source]
	for range contract.MaxCredits * 2 {
		if doc, err = voxbuild.AddCredit(doc, space.Credit{Title: "Again"}); err != nil {
			t.Fatal(err)
		}
	}
	os.WriteFile(filepath.Join(src, voxbuild.Source), doc, 0o644)
	got, err := voxbuild.Load(src)
	if err != nil {
		t.Fatal(err)
	}
	list, _ := got.Get("credits")
	if l := list.([]any); len(l) != contract.MaxCredits || !strings.Contains(string(doc), "remix-a") {
		t.Fatalf("%d credits", len(l))
	}
}
