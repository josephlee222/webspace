package rt

import (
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
