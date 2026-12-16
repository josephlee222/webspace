package rt

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestCleanName(t *testing.T) {
	cases := map[string]string{
		"Ada":                   "Ada",
		"  Bo  ":                "Bo",
		"":                      DefaultName,
		"\x00\x07":              DefaultName,
		"Zo​ë":                  "Zoë",
		"bad\xffutf8":           "badutf8",
		strings.Repeat("é", 40): strings.Repeat("é", MaxNameRunes),
	}
	for in, want := range cases {
		if got := cleanName(in); got != want {
			t.Errorf("cleanName(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestCleanAvatarURL(t *testing.T) {
	for in, want := range map[string]string{
		"https://a.example/x.glb":                      "https://a.example/x.glb",
		"http://lan.local/x.glb":                       "http://lan.local/x.glb",
		"file:///etc/passwd":                           "",
		"javascript:alert(1)":                          "",
		"/relative.glb":                                "",
		"https://" + strings.Repeat("a", MaxAvatarURL): "",
	} {
		if got := cleanAvatarURL(in); got != want {
			t.Errorf("cleanAvatarURL(%q) = %q", in, got)
		}
	}
}

func TestClientIP(t *testing.T) {
	r := httptest.NewRequest("GET", "/rt", nil)
	r.RemoteAddr = "10.0.0.5:4321"
	r.Header.Set("X-Forwarded-For", "6.6.6.6, 203.0.113.9")
	if got := clientIP(r, false); got != "10.0.0.5" {
		t.Errorf("direct: %s", got)
	}
	if got := clientIP(r, true); got != "203.0.113.9" {
		t.Errorf("behind proxy: %s", got)
	}
	l := newIPLimiter(2)
	if !l.acquire("a") || !l.acquire("a") || l.acquire("a") || !l.acquire("b") {
		t.Fatal("limiter counts wrong")
	}
	l.release("a")
	if !l.acquire("a") {
		t.Fatal("release did not free a slot")
	}
}
