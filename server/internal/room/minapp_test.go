package room

import (
	"strings"
	"testing"
)

func TestTooOld(t *testing.T) {
	cases := []struct {
		have, need string
		refused    bool
	}{
		{"0.2.1 (Android)", "0.3.0", true},
		{"0.3.0 (Windows)", "0.3.0", false},
		{"0.10.0", "0.3.0", false},
		{"1.0.0", "0.3.5", false},
		{"0.3.4 (iOS)", "0.3.5", true},
		{"loadbot", "0.3.0", false}, // tools name no version
		{"", "0.3.0", false},
		{"0.1.0", "", false},
	}
	for _, c := range cases {
		msg := tooOld(c.have, c.need)
		if (msg != "") != c.refused {
			t.Errorf("tooOld(%q, %q) = %q", c.have, c.need, msg)
		}
	}
	if msg := tooOld("0.3.0 (Android)", "0.3.5"); !strings.Contains(msg, "0.3.5 or newer") || !strings.Contains(msg, "you have 0.3.0") {
		t.Errorf("message %q names both versions", msg)
	}
	// Apps before 0.3.0 all said 0.1.0, so their version is left out.
	if msg := tooOld("0.1.0 (Android)", "0.3.0"); msg != "this space needs app 0.3.0 or newer: please update the app" {
		t.Errorf("old app message %q", msg)
	}
}
