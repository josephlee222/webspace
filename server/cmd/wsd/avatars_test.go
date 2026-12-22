package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"net/http"
	"path/filepath"
	"testing"

	"github.com/josephlee222/webspace/server/internal/config"
	protogo "github.com/josephlee222/webspace/server/proto"
)

// riggedGLB is the smallest file the avatar budget accepts.
func riggedGLB() []byte {
	js := []byte(`{"asset":{"version":"2.0"},"nodes":[{"name":"hips"}],"skins":[{"joints":[0]}]}`)
	for len(js)%4 != 0 {
		js = append(js, ' ')
	}
	var b bytes.Buffer
	b.WriteString("glTF")
	_ = binary.Write(&b, binary.LittleEndian, uint32(2))
	_ = binary.Write(&b, binary.LittleEndian, uint32(20+len(js)))
	_ = binary.Write(&b, binary.LittleEndian, uint32(len(js)))
	_ = binary.Write(&b, binary.LittleEndian, uint32(0x4E4F534A))
	b.Write(js)
	return b.Bytes()
}

// TestSharedAvatarFlow is the app's join: the session answer names the
// avatars endpoint, the app HEADs and PUTs its file with the session token,
// says "sha256:<hex>" in its Hello, and the next person sees that ref and
// fetches the file.
func TestSharedAvatarFlow(t *testing.T) {
	srv := startServerWith(t, handlerOptions{
		Realtime: config.Realtime{MaxConnsPerIP: 4},
		Avatars:  config.Avatars{Enabled: true, Dir: filepath.Join(t.TempDir(), "avatars"), QuotaMB: 16, PerHour: 5},
	})
	file := riggedGLB()
	sum := sha256.Sum256(file)
	id := hex.EncodeToString(sum[:])
	ref := "sha256:" + id

	upload := func(session map[string]any) {
		base, _ := session["avatars"].(string)
		if base != "/api/avatars/" {
			t.Fatalf("session answer avatars = %q", base)
		}
		head, _ := http.Head(srv.URL + base + id)
		if head.StatusCode != http.StatusNotFound {
			t.Fatalf("HEAD before upload: %d", head.StatusCode)
		}
		req, _ := http.NewRequest(http.MethodPut, srv.URL+base+id, bytes.NewReader(file))
		req.Header.Set("Authorization", "Bearer "+session["token"].(string))
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != http.StatusCreated {
			t.Fatalf("PUT: %d", resp.StatusCode)
		}
	}
	_, _, _ = connectWith(t, srv, protogo.Hello{Name: "Ada", AvatarURL: ref, ClientVersion: "test"}, upload)
	_, w, _ := connectWith(t, srv, protogo.Hello{Name: "Bo", AvatarURL: "builtin:bo", ClientVersion: "test"}, nil)
	refs := map[string]string{}
	for _, u := range w.Users {
		refs[u.Name] = u.AvatarURL
	}
	if refs["Ada"] != ref || refs["Bo"] != "builtin:bo" {
		t.Fatalf("avatar refs in Welcome: %v", refs)
	}
	resp, err := http.Get(srv.URL + "/api/avatars/" + id)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET: %d", resp.StatusCode)
	}
}

// Without [avatars] the session answer has no endpoint and shared refs
// are dropped (nobody could fetch them), but built-in choices still show.
func TestSharedAvatarsOff(t *testing.T) {
	srv := startServer(t)
	ref := "sha256:" + hex.EncodeToString(make([]byte, 32))
	_, _, session := connectWith(t, srv, protogo.Hello{Name: "Ada", AvatarURL: ref, ClientVersion: "test"}, nil)
	if _, ok := session["avatars"]; ok {
		t.Fatal("session answer names an avatars endpoint with avatars off")
	}
	_, w, _ := connectWith(t, srv, protogo.Hello{Name: "Bo", AvatarURL: "builtin:bo", ClientVersion: "test"}, nil)
	for _, u := range w.Users {
		want := map[string]string{"Ada": "", "Bo": "builtin:bo"}[u.Name]
		if u.AvatarURL != want {
			t.Errorf("%s's avatar %q, want %q", u.Name, u.AvatarURL, want)
		}
	}
	resp, _ := http.Get(srv.URL + "/api/avatars/" + hex.EncodeToString(make([]byte, 32)))
	resp.Body.Close()
	if resp.StatusCode == http.StatusOK {
		t.Fatal("avatars served while off")
	}
}
