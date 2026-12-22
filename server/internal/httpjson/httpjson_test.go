package httpjson

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestFailAnswersCodeAndMessage(t *testing.T) {
	w := httptest.NewRecorder()
	Fail(w, http.StatusTeapot, "teapot", "short and stout")
	if w.Code != http.StatusTeapot || strings.TrimSpace(w.Body.String()) != `{"error":"teapot","message":"short and stout"}` {
		t.Errorf("answered %d %s", w.Code, w.Body)
	}
	for k, want := range map[string]string{"Content-Type": "application/json", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"} {
		if got := w.Header().Get(k); got != want {
			t.Errorf("%s %q, want %q", k, got, want)
		}
	}
}

func TestReadLimitsAndFields(t *testing.T) {
	type body struct{ Name string }
	for _, c := range []struct {
		text         string
		loose, exact int // status; 0: read
	}{
		{`{"name": "ada"}`, 0, 0},
		{`{"name": "ada", "x": 1}`, 0, http.StatusBadRequest},
		{`{"name": `, http.StatusBadRequest, http.StatusBadRequest},
		{`{"name": "` + strings.Repeat("a", 64) + `"}`, http.StatusRequestEntityTooLarge, http.StatusRequestEntityTooLarge},
	} {
		for want, read := range map[*int]func(http.ResponseWriter, *http.Request, int64, any) error{&c.loose: Read, &c.exact: ReadStrict} {
			var b body
			err := read(httptest.NewRecorder(), httptest.NewRequest(http.MethodPost, "/", strings.NewReader(c.text)), 32, &b)
			if err == nil && (*want != 0 || b.Name != "ada") || err != nil && Status(err) != *want {
				t.Errorf("%.30s: %+v %v, want %d", c.text, b, err, *want)
			}
		}
	}
	if _, err := ReadAll(httptest.NewRecorder(), httptest.NewRequest(http.MethodPost, "/", strings.NewReader("12345")), 4); !TooBig(err) {
		t.Errorf("5 bytes of 4: %v", err)
	}
}
