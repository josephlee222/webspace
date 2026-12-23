package textclean

import (
	"strings"
	"testing"
)

func TestClean(t *testing.T) {
	zalgo := "a" + strings.Repeat("\u0301", 50) + "b"
	cases := []struct {
		name, in, want string
		newlines       bool
	}{
		{"plain", "hello", "hello", false},
		{"zalgo", zalgo, "a\u0301\u0301\u0301b", false},
		{"vietnamese", "Nguyễn Việt", "Nguyễn Việt", false},
		{"decomposed vietnamese", "e\u0302\u0303", "e\u0302\u0303", false},
		{"devanagari", "क्षत्रिय", "क्षत्रिय", false},
		{"emoji family", "👨\u200d👩\u200d👧", "👨\u200d👩\u200d👧", false},
		{"bidi override", "evil\u202Egnp.exe", "evilgnp.exe", false},
		{"isolates", "a\u2066b\u2069", "ab", false},
		{"controls", "a\x00b\x1b[31mc\x7f", "ab[31mc", false},
		{"newline dropped", "a\nb", "ab", false},
		{"newline kept", "a\nb", "a\nb", true},
		{"marks reset per letter", "a\u0301\u0301\u0301b\u0301\u0301\u0301", "a\u0301\u0301\u0301b\u0301\u0301\u0301", false},
		{"invalid utf8", "a\xffb", "ab", false},
	}
	for _, c := range cases {
		if got := Clean(c.in, c.newlines); got != c.want {
			t.Errorf("%s: Clean(%q) = %q, want %q", c.name, c.in, got, c.want)
		}
	}
}

func TestLine(t *testing.T) {
	for _, c := range []struct {
		in    string
		limit int
		want  string
	}{
		{"  Ada\n Lovelace ", 32, "Ada Lovelace"},
		{"\u202e\t", 32, ""},
		{"éééé", 3, "ééé"},
		{"ab cd", 3, "ab"}, // no space left at the cut
	} {
		if got := Line(c.in, c.limit); got != c.want {
			t.Errorf("Line(%q, %d) = %q, want %q", c.in, c.limit, got, c.want)
		}
	}
}

func BenchmarkClean(b *testing.B) {
	s := strings.Repeat("hello world, Nguyễn ", 25)
	for b.Loop() {
		Clean(s, false)
	}
}
