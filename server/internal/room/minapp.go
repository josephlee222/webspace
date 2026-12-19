package room

import (
	"fmt"
	"regexp"
	"strconv"
)

// min_app (v0.3 M18.6): a space whose logic.json names min_app refuses
// apps older than that at join, with a ProtocolMismatch kick that names
// both versions, rather than letting an older app play a game it draws
// half of (no prop sets, no NPCs). The version comes from Hello's
// client_version ("0.3.0 (Android)"); a client that names no version (a
// tool such as loadbot) is let in.
//
// Apps before 0.3.0 always said 0.1.0 (their native core's version was a
// fixed placeholder), so the message names their version only from 0.3.0 on.

var firstTrueVersion = [3]int{0, 3, 0}

var appVersionRE = regexp.MustCompile(`^(\d{1,3})\.(\d{1,3})\.(\d{1,3})`)

// parseVersion reads the version at the start of s.
func parseVersion(s string) ([3]int, bool) {
	m := appVersionRE.FindStringSubmatch(s)
	if m == nil {
		return [3]int{}, false
	}
	var v [3]int
	for i := range v {
		v[i], _ = strconv.Atoi(m[i+1])
	}
	return v, true
}

// tooOld returns the kick message when an app of version `have` may not
// join a space that needs `need`, else "".
func tooOld(have, need string) string {
	want, ok := parseVersion(need)
	if !ok {
		return ""
	}
	got, ok := parseVersion(have)
	if !ok {
		return ""
	}
	for i := range got {
		if got[i] != want[i] {
			if got[i] > want[i] {
				return ""
			}
			if !older(got, firstTrueVersion) {
				return fmt.Sprintf("this space needs app %d.%d.%d or newer (you have %d.%d.%d): please update the app",
					want[0], want[1], want[2], got[0], got[1], got[2])
			}
			return fmt.Sprintf("this space needs app %d.%d.%d or newer: please update the app", want[0], want[1], want[2])
		}
	}
	return ""
}

// older reports whether a comes before b.
func older(a, b [3]int) bool {
	for i := range a {
		if a[i] != b[i] {
			return a[i] < b[i]
		}
	}
	return false
}
