package avatars

import (
	"bufio"
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/gltfstat"
)

// fakeAuth accepts "good-<key>" tokens.
type fakeAuth struct{}

func (fakeAuth) Verify(tok string) (auth.Claims, error) {
	if k, ok := strings.CutPrefix(tok, "good-"); ok {
		return auth.Claims{Key: k, Space: "/plaza"}, nil
	}
	return auth.Claims{}, auth.ErrBadToken
}

// avatar is a small rigged GLB; pad makes distinct files of a chosen size.
func avatar(pad int) []byte {
	js := []byte(`{"asset":{"version":"2.0"},"nodes":[{"name":"hips"}],"skins":[{"joints":[0]}],"extras":"` +
		strings.Repeat("x", pad) + `"}`)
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

func idOf(b []byte) string {
	h := sha256.Sum256(b)
	return hex.EncodeToString(h[:])
}

type clock struct{ t time.Time }

func (c *clock) now() time.Time { return c.t }

func newStore(t *testing.T, dir string, quota int64, perHour int, clk *clock) (*Store, http.Handler) {
	t.Helper()
	s, err := New(Config{Dir: dir, QuotaBytes: quota, PerHour: perHour, Auth: fakeAuth{}, Now: clk.now})
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	s.Register(mux)
	return s, mux
}

func do(h http.Handler, method, id, token string, body []byte) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, Path+id, bytes.NewReader(body))
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	req.RemoteAddr = "192.0.2.1:5000"
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestUploadThenFetch(t *testing.T) {
	clk := &clock{time.Unix(1_800_000_000, 0)}
	_, h := newStore(t, t.TempDir(), 1<<30, 20, clk)
	file := avatar(10)
	id := idOf(file)

	if rec := do(h, http.MethodHead, id, "", nil); rec.Code != http.StatusNotFound {
		t.Fatalf("HEAD before upload: %d", rec.Code)
	}
	if rec := do(h, http.MethodPut, id, "", file); rec.Code != http.StatusUnauthorized {
		t.Fatalf("PUT without token: %d", rec.Code)
	}
	if rec := do(h, http.MethodPut, id, "forged", file); rec.Code != http.StatusUnauthorized {
		t.Fatalf("PUT with a bad token: %d", rec.Code)
	}
	if rec := do(h, http.MethodPut, id, "good-ada", file); rec.Code != http.StatusCreated {
		t.Fatalf("PUT: %d %s", rec.Code, rec.Body)
	}
	if rec := do(h, http.MethodPut, id, "good-bo", file); rec.Code != http.StatusOK {
		t.Fatalf("second PUT of the same file: %d", rec.Code)
	}
	rec := do(h, http.MethodHead, id, "", nil)
	if rec.Code != http.StatusOK || rec.Header().Get("Content-Length") != strconv.Itoa(len(file)) {
		t.Fatalf("HEAD after upload: %d len %q", rec.Code, rec.Header().Get("Content-Length"))
	}
	rec = do(h, http.MethodGet, id, "", nil)
	if rec.Code != http.StatusOK || !bytes.Equal(rec.Body.Bytes(), file) {
		t.Fatalf("GET: %d", rec.Code)
	}
	if ct, cc := rec.Header().Get("Content-Type"), rec.Header().Get("Cache-Control"); ct != ContentType || !strings.Contains(cc, "immutable") {
		t.Errorf("headers: %q %q", ct, cc)
	}
}

func TestRefusesBadUploads(t *testing.T) {
	clk := &clock{time.Unix(1_800_000_000, 0)}
	s, h := newStore(t, t.TempDir(), 1<<30, 100, clk)
	file := avatar(10)

	cases := []struct {
		name string
		id   string
		body []byte
		code int
		err  string
	}{
		{"wrong hash", idOf(avatar(11)), file, http.StatusBadRequest, CodeHashMismatch},
		{"upper-case name", strings.ToUpper(idOf(file)), file, http.StatusBadRequest, CodeBadRequest},
		{"not a GLB", idOf([]byte("hello")), []byte("hello"), http.StatusUnprocessableEntity, CodeNotAvatar},
		{"too large", idOf(avatar(8 << 20)), avatar(8 << 20), http.StatusRequestEntityTooLarge, CodeTooLarge},
	}
	unrigged := []byte(strings.Replace(string(avatar(10)), `"skins":[{"joints":[0]}]`, `"skins":[{"joints":[ ]}]`, 1))
	cases = append(cases, struct {
		name string
		id   string
		body []byte
		code int
		err  string
	}{"no skeleton", idOf(unrigged), unrigged, http.StatusUnprocessableEntity, CodeNotAvatar})
	for _, c := range cases {
		rec := do(h, http.MethodPut, c.id, "good-ada", c.body)
		if rec.Code != c.code || !strings.Contains(rec.Body.String(), `"`+c.err+`"`) {
			t.Errorf("%s: %d %s", c.name, rec.Code, rec.Body)
		}
	}
	if n, _ := s.Usage(); n != 0 {
		t.Errorf("%d files stored", n)
	}
	left, _ := os.ReadDir(s.cfg.Dir)
	if len(left) != 0 {
		t.Errorf("left behind: %v", left)
	}
}

func TestOverBudget(t *testing.T) {
	clk := &clock{time.Unix(1_800_000_000, 0)}
	s, err := New(Config{Dir: t.TempDir(), QuotaBytes: 1 << 30, PerHour: 10, Auth: fakeAuth{}, Now: clk.now,
		Budget: gltfstat.AvatarBudget{Bytes: 8 << 20, Triangles: 1, Textures: 1, TextureSide: 1, Materials: 1, Bones: 0, SpringChains: 1}})
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	s.Register(mux)
	file := avatar(3)
	rec := do(mux, http.MethodPut, idOf(file), "good-ada", file)
	if rec.Code != http.StatusUnprocessableEntity || !strings.Contains(rec.Body.String(), "bones is 1, limit 0") {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
}

func TestRateLimitPerPersonAndAddress(t *testing.T) {
	clk := &clock{time.Unix(1_800_000_000, 0)}
	_, h := newStore(t, t.TempDir(), 1<<30, 2, clk)
	put := func(pad int, tok string) int {
		f := avatar(pad)
		return do(h, http.MethodPut, idOf(f), tok, f).Code
	}
	if put(1, "good-ada") != http.StatusCreated || put(2, "good-ada") != http.StatusCreated {
		t.Fatal("first two uploads refused")
	}
	if c := put(3, "good-ada"); c != http.StatusTooManyRequests {
		t.Fatalf("third upload in an hour: %d", c)
	}
	// Another key from the same address is limited too (keys are free).
	if c := put(4, "good-bo"); c != http.StatusTooManyRequests {
		t.Fatalf("same address, new key: %d", c)
	}
	clk.t = clk.t.Add(61 * time.Minute)
	if c := put(5, "good-ada"); c != http.StatusCreated {
		t.Fatalf("after an hour: %d", c)
	}
}

func TestQuotaEvictsLeastRecentlyUsed(t *testing.T) {
	clk := &clock{time.Unix(1_800_000_000, 0)}
	dir := t.TempDir()
	a, b, c := avatar(100), avatar(101), avatar(102)
	quota := int64(len(a) + len(b) + 10) // room for two
	s, h := newStore(t, dir, quota, 100, clk)
	for _, f := range [][]byte{a, b} {
		clk.t = clk.t.Add(time.Minute)
		if rec := do(h, http.MethodPut, idOf(f), "good-ada", f); rec.Code != http.StatusCreated {
			t.Fatalf("PUT %d", rec.Code)
		}
	}
	clk.t = clk.t.Add(time.Minute)
	do(h, http.MethodGet, idOf(a), "", nil) // a is now more recent than b
	clk.t = clk.t.Add(time.Minute)
	if rec := do(h, http.MethodPut, idOf(c), "good-ada", c); rec.Code != http.StatusCreated {
		t.Fatalf("PUT c %d", rec.Code)
	}
	if !s.Has(idOf(a)) || s.Has(idOf(b)) || !s.Has(idOf(c)) {
		t.Fatalf("a %v b %v c %v; want b evicted", s.Has(idOf(a)), s.Has(idOf(b)), s.Has(idOf(c)))
	}
	if _, err := os.Stat(filepath.Join(dir, idOf(b)+".glb")); !errors.Is(err, os.ErrNotExist) {
		t.Errorf("b's file still there: %v", err)
	}

	// A restart indexes what is on disk and drops half-written uploads.
	_ = os.WriteFile(filepath.Join(dir, ".upload-123"), []byte("partial"), 0o600)
	_ = os.WriteFile(filepath.Join(dir, "notes.txt"), []byte("kept"), 0o600)
	s2, _ := newStore(t, dir, quota, 100, clk)
	if n, total := s2.Usage(); n != 2 || total != int64(len(a)+len(c)) {
		t.Errorf("after restart: %d files, %d bytes", n, total)
	}
	if _, err := os.Stat(filepath.Join(dir, ".upload-123")); !errors.Is(err, os.ErrNotExist) {
		t.Error("partial upload kept")
	}
}

func TestStalledUploadIsDropped(t *testing.T) {
	dir := t.TempDir()
	s, err := New(Config{Dir: dir, PerHour: 10, Auth: fakeAuth{}, UploadTimeout: 200 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	s.Register(mux)
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)

	// Promise 1000 bytes, send 10, then stall.
	conn, err := net.Dial("tcp", srv.Listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	id := idOf(avatar(0))
	fmt.Fprintf(conn, "PUT %s%s HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer good-k\r\nContent-Length: 1000\r\n\r\n0123456789", Path, id)
	_ = conn.SetReadDeadline(time.Now().Add(5 * time.Second))
	start := time.Now()
	resp, err := http.ReadResponse(bufio.NewReader(conn), nil)
	if err != nil {
		t.Fatalf("no answer to a stalled upload: %v", err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("status %d, want 400", resp.StatusCode)
	}
	if took := time.Since(start); took > 3*time.Second {
		t.Fatalf("stalled upload held for %v", took)
	}
	left, _ := filepath.Glob(filepath.Join(dir, ".upload-*"))
	if len(left) != 0 {
		t.Fatalf("temporary files left: %v", left)
	}
}
