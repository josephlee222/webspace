package health

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
)

func check(t *testing.T, c Config) (int, Answer) {
	t.Helper()
	w := httptest.NewRecorder()
	Handler(c).ServeHTTP(w, httptest.NewRequest(http.MethodGet, Path, nil))
	var a Answer
	if err := json.Unmarshal(w.Body.Bytes(), &a); err != nil {
		t.Fatal(err)
	}
	return w.Code, a
}

func TestHealth(t *testing.T) {
	code, a := check(t, Config{Version: "0.4.0-dev"})
	if code != 200 || !a.OK || a.Store != "off" || a.Stalled == nil || a.Version != "0.4.0-dev" {
		t.Fatalf("bare: %d %+v", code, a)
	}
	code, a = check(t, Config{Store: func() error { return nil }, Stalled: func() []string { return nil }})
	if code != 200 || a.Store != "ok" {
		t.Fatalf("healthy: %d %+v", code, a)
	}
	code, a = check(t, Config{Store: func() error { return errors.New("timeout") }})
	if code != 503 || a.OK || a.Store != "timeout" {
		t.Fatalf("store down: %d %+v", code, a)
	}
	code, a = check(t, Config{Stalled: func() []string { return []string{"/farm#1"} }})
	if code != 503 || len(a.Stalled) != 1 {
		t.Fatalf("stuck room: %d %+v", code, a)
	}
}
