// Package textclean tidies the text people send each other (names and
// chat) so that it cannot hide or bury other text on screen.
//
// It removes control characters and the bidirectional override, embedding
// and isolate characters (which can make text read backwards, e.g. a name
// that looks like someone else's), and keeps at most MaxMarks combining
// marks after each letter ("Zalgo" text stacks hundreds of them into a
// tall smear that covers the lines around it). Joiners (U+200C, U+200D)
// stay: emoji sequences and several scripts need them.
package textclean

import (
	"strings"
	"unicode"
	"unicode/utf8"
)

// MaxMarks is how many combining marks may follow one letter. Real text
// needs up to about three (Vietnamese, Thai and Devanagari stack two or
// three).
const MaxMarks = 3

// Clean returns s as valid UTF-8 without control or bidi-control
// characters and with at most MaxMarks combining marks per letter. When
// keepNewlines is set, "\n" survives (other controls never do).
func Clean(s string, keepNewlines bool) string {
	s = strings.ToValidUTF8(s, "")
	var b strings.Builder
	b.Grow(len(s))
	marks := 0
	for _, r := range s {
		switch {
		case r == '\n' && keepNewlines:
			marks = 0
		case bidiControl(r), unicode.IsControl(r):
			continue
		case unicode.In(r, unicode.Mn, unicode.Me):
			marks++
			if marks > MaxMarks {
				continue
			}
		default:
			marks = 0
		}
		b.WriteRune(r)
	}
	return b.String()
}

// Line returns s on one line for a name or a short message: cleaned, only
// printable characters, trimmed, and at most limit characters long.
func Line(s string, limit int) string {
	s = strings.TrimSpace(strings.Map(func(r rune) rune {
		if !unicode.IsPrint(r) {
			return -1
		}
		return r
	}, Clean(s, false)))
	if utf8.RuneCountInString(s) > limit {
		s = strings.TrimSpace(string([]rune(s)[:limit]))
	}
	return s
}

// bidiControl reports the characters that change text direction: the
// embeddings and overrides U+202A..U+202E, the isolates U+2066..U+2069 and
// the marks U+200E, U+200F and U+061C.
func bidiControl(r rune) bool {
	return (r >= 0x202A && r <= 0x202E) || (r >= 0x2066 && r <= 0x2069) ||
		r == 0x200E || r == 0x200F || r == 0x061C
}
