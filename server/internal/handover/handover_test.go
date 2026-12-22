package handover

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type clock struct{ t time.Time }

func (c *clock) now() time.Time { return c.t }

func server(t *testing.T) (*http.ServeMux, *clock) {
	t.Helper()
	c := &clock{t: time.Unix(1_800_000_000, 0)}
	mux := http.NewServeMux()
	New(Config{Now: c.now}).Register(mux)
	return mux, c
}

func do(mux http.Handler, method, path, word, body string) (int, map[string]any) {
	r := httptest.NewRequest(method, path, strings.NewReader(body))
	if word != "" {
		r.Header.Set("Authorization", "Bearer "+word)
	}
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, r)
	var out map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out
}

func ask(t *testing.T, mux http.Handler) (path, word string) {
	t.Helper()
	code, d := do(mux, "POST", Path, "", "")
	if code != http.StatusCreated || d["expires_in"] != 120.0 {
		t.Fatalf("asking for a code: %d %v", code, d)
	}
	return Path + "/" + d["id"].(string), d["read"].(string)
}

func want(t *testing.T, what string, got, code int) {
	t.Helper()
	if got != code {
		t.Errorf("%s: %d, want %d", what, got, code)
	}
}

func TestMessageGoesToTheBrowserThatAskedOnce(t *testing.T) {
	mux, _ := server(t)
	path, word := ask(t, mux)
	code, _ := do(mux, "GET", path, word, "")
	want(t, "before the app answered", code, http.StatusAccepted)
	code, _ = do(mux, "PUT", path, "", `{"message":"c2VhbGVk"}`)
	want(t, "the app's message", code, http.StatusNoContent)
	code, _ = do(mux, "GET", path, "", "")
	want(t, "reading without the word", code, http.StatusNotFound)
	code, d := do(mux, "GET", path, word, "")
	if code != http.StatusOK || d["message"] != "c2VhbGVk" {
		t.Errorf("reading: %d %v", code, d)
	}
	code, _ = do(mux, "GET", path, word, "")
	want(t, "reading again", code, http.StatusNotFound)
	code, d = do(mux, "PUT", path, "", `{"message":"b3RoZXI"}`)
	if code != http.StatusConflict || d["error"] != "used" {
		t.Errorf("a used code: %d %v", code, d)
	}
}

func TestCodesExpire(t *testing.T) {
	mux, c := server(t)
	path, word := ask(t, mux)
	c.t = c.t.Add(Lifetime)
	code, d := do(mux, "PUT", path, "", `{"message":"c2VhbGVk"}`)
	if code != http.StatusNotFound || d["error"] != "gone" {
		t.Errorf("a late app: %d %v", code, d)
	}
	code, _ = do(mux, "GET", path, word, "")
	want(t, "a late browser", code, http.StatusNotFound)
}

func TestBadMessagesAndTooManyCodesAreRefused(t *testing.T) {
	mux, _ := server(t)
	path, _ := ask(t, mux)
	for _, body := range []string{"", "{}", `{"message":"not base64!"}`, `{"message":"` + strings.Repeat("A", maxMessage+4) + `"}`} {
		if code, _ := do(mux, "PUT", path, "", body); code < 400 || code >= 500 {
			t.Errorf("message %.30q: %d", body, code)
		}
	}
	code := 0
	for range PerMinute {
		code, _ = do(mux, "POST", Path, "", "")
	}
	want(t, "one code too many", code, http.StatusTooManyRequests)
}
