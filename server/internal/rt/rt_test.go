package rt

import (
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/contract"
)

func TestCleanName(t *testing.T) {
	cases := map[string]string{
		"Ada":                               "Ada",
		"  Bo  ":                            "Bo",
		"":                                  DefaultName,
		"\x00\x07":                          DefaultName,
		"Zo​ë":                              "Zoë",
		"bad\xffutf8":                       "badutf8",
		strings.Repeat("é", 40):             strings.Repeat("é", contract.MaxNameLen),
		"Bo" + strings.Repeat("\u0300", 30): "Bo\u0300\u0300\u0300",
		"\u202Enimda":                       "nimda",
	}
	for in, want := range cases {
		if got := cleanName(in); got != want {
			t.Errorf("cleanName(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestCleanAvatarRef(t *testing.T) {
	sha := strings.Repeat("ab", 32)
	for _, c := range []struct {
		in     string
		shared bool
		want   string
	}{
		{"builtin:bo", false, "builtin:bo"},
		{"builtin:ada_2-x", false, "builtin:ada_2-x"},
		{"builtin:", false, ""},
		{"builtin:Bo", false, ""},
		{"builtin:../x", false, ""},
		{"builtin:" + strings.Repeat("a", MaxBuiltinName+1), false, ""},
		{"sha256:" + sha, true, "sha256:" + sha},
		{"sha256:" + sha, false, ""}, // this server keeps no avatars
		{"sha256:" + strings.ToUpper(sha), true, ""},
		{"sha256:abc", true, ""},
		{"https://a.example/x.glb", true, ""}, // apps fetch only from the space's own server
		{"javascript:alert(1)", true, ""},
	} {
		if got := cleanAvatarRef(c.in, c.shared); got != c.want {
			t.Errorf("cleanAvatarRef(%q, %v) = %q, want %q", c.in, c.shared, got, c.want)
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
