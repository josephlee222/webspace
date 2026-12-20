package audit

import (
	"fmt"
	"testing"
	"time"
)

func TestRecentIsNewestFirstAndBounded(t *testing.T) {
	at := time.Unix(1000, 0)
	l := New(func() time.Time { at = at.Add(time.Second); return at })
	for i := range Keep + 5 {
		l.Add("admin", "kick", fmt.Sprint(i))
	}
	got := l.Recent(3)
	if len(got) != 3 || got[0].Text != fmt.Sprint(Keep+4) || got[2].Text != fmt.Sprint(Keep+2) {
		t.Fatalf("recent: %+v", got)
	}
	if all := l.Recent(Keep * 2); len(all) != Keep || all[Keep-1].Text != "5" {
		t.Fatalf("kept %d, oldest %q", len(all), all[len(all)-1].Text)
	}
	var none *Log
	none.Add("x", "y", "z")
	if r := none.Recent(5); r == nil || len(r) != 0 {
		t.Fatalf("nil log: %v", r)
	}
}
