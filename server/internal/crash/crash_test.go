package crash

import (
	"bufio"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func newStore(t *testing.T, max, perHour int, now *time.Time) (*Store, *httptest.Server) {
	t.Helper()
	s, err := New(Config{Dir: filepath.Join(t.TempDir(), "crash"), MaxReports: max, PerHour: perHour,
		Now: func() time.Time { return *now }})
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	s.Register(mux)
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return s, srv
}

func post(t *testing.T, url, body string) *http.Response {
	t.Helper()
	resp, err := http.Post(url+Path, "application/json", strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	return resp
}

func TestReportIsStored(t *testing.T) {
	now := time.Date(2026, 12, 17, 10, 0, 0, 0, time.UTC)
	s, srv := newStore(t, 10, 10, &now)
	resp := post(t, srv.URL, `{"reason":"unclean_exit","crashed":true,"app_version":"0.1.0","log":"Program crashed with signal 4"}`)
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("status %d", resp.StatusCode)
	}
	names := s.List()
	if len(names) != 1 || !strings.HasPrefix(names[0], "20261217-100000-") {
		t.Fatalf("files %v", names)
	}
	data, _ := os.ReadFile(filepath.Join(s.cfg.Dir, names[0]))
	var got map[string]any
	if err := json.Unmarshal(data, &got); err != nil {
		t.Fatal(err)
	}
	if got["received"] != "2026-12-17T10:00:00Z" || got["crashed"] != true || got["app_version"] != "0.1.0" {
		t.Fatalf("report %v", got)
	}
}

func TestBadReportsAreRefused(t *testing.T) {
	now := time.Now()
	s, srv := newStore(t, 10, 100, &now)
	for _, body := range []string{"not json", "[1,2]", "null", `"text"`} {
		if resp := post(t, srv.URL, body); resp.StatusCode != http.StatusBadRequest {
			t.Errorf("%q: status %d", body, resp.StatusCode)
		}
	}
	big := `{"log":"` + strings.Repeat("x", MaxBytes) + `"}`
	if resp := post(t, srv.URL, big); resp.StatusCode != http.StatusRequestEntityTooLarge {
		t.Errorf("large: status %d", resp.StatusCode)
	}
	// Only POST is served.
	resp, err := http.Get(srv.URL + Path)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusMethodNotAllowed {
		t.Errorf("GET: status %d", resp.StatusCode)
	}
	if n := len(s.List()); n != 0 {
		t.Errorf("%d files saved from bad reports", n)
	}
}

func TestRateLimitPerAddress(t *testing.T) {
	now := time.Date(2026, 12, 17, 10, 0, 0, 0, time.UTC)
	_, srv := newStore(t, 100, 3, &now)
	for i := 0; i < 3; i++ {
		if resp := post(t, srv.URL, `{}`); resp.StatusCode != http.StatusCreated {
			t.Fatalf("report %d: status %d", i, resp.StatusCode)
		}
		now = now.Add(time.Second)
	}
	if resp := post(t, srv.URL, `{}`); resp.StatusCode != http.StatusTooManyRequests {
		t.Fatalf("4th report: status %d", resp.StatusCode)
	}
	now = now.Add(time.Hour)
	if resp := post(t, srv.URL, `{}`); resp.StatusCode != http.StatusCreated {
		t.Fatalf("an hour later: status %d", resp.StatusCode)
	}
}

func TestOldestReportsAreDeleted(t *testing.T) {
	now := time.Date(2026, 12, 17, 10, 0, 0, 0, time.UTC)
	s, srv := newStore(t, 3, 100, &now)
	for i := 0; i < 5; i++ {
		post(t, srv.URL, `{}`)
		now = now.Add(time.Second)
	}
	names := s.List()
	if len(names) != 3 || !strings.HasPrefix(names[0], "20261217-100002-") {
		t.Fatalf("kept %v", names)
	}
}

func TestStalledReportIsDropped(t *testing.T) {
	s, err := New(Config{Dir: t.TempDir(), MaxReports: 10, PerHour: 10, ReadTimeout: 200 * time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	s.Register(mux)
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	conn, err := net.Dial("tcp", srv.Listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	fmt.Fprintf(conn, "POST %s HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Length: 100\r\n\r\n{", Path)
	_ = conn.SetReadDeadline(time.Now().Add(5 * time.Second))
	resp, err := http.ReadResponse(bufio.NewReader(conn), nil)
	if err != nil {
		t.Fatalf("no answer to a stalled report: %v", err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("status %d, want 400", resp.StatusCode)
	}
}
