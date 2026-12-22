package main

import (
	"bytes"
	"os"
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestReport(t *testing.T) {
	a, b := &bot{}, &bot{}
	a.bytes.Store(20 * 1024)
	a.snaps.Store(200)
	b.bytes.Store(40 * 1024)
	b.snaps.Store(190)
	b.maxGap.Store(int64(120 * time.Millisecond))
	b.dropped.Store(true)
	r := report([]*bot{a, b}, 10*time.Second)
	if r.AvgKBps != 3 || r.MaxKBps != 4 || r.MinHz != 19 || r.AvgHz != 19.5 || r.MaxGapMS != 120 || r.Dropped != 1 {
		t.Fatalf("report %+v", r)
	}
}

func TestProcessCPU(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("Linux only")
	}
	before, err := processCPU(os.Getpid())
	if err != nil {
		t.Fatal(err)
	}
	for end := time.Now().Add(100 * time.Millisecond); time.Now().Before(end); {
	}
	after, _ := processCPU(os.Getpid())
	if after <= before {
		t.Fatalf("cpu did not grow: %v -> %v", before, after)
	}
}

func TestBadFlags(t *testing.T) {
	var out, errb bytes.Buffer
	if code := run([]string{"-url", "ftp://x/plaza"}, &out, &errb); code != 2 || !strings.Contains(errb.String(), "-url") {
		t.Fatalf("exit %d, stderr %q", code, errb.String())
	}
}

func TestUnreachableServerFails(t *testing.T) {
	var out, errb bytes.Buffer
	if code := run([]string{"-url", "http://127.0.0.1:1/plaza", "-n", "2", "-ramp", "0"}, &out, &errb); code != 1 {
		t.Fatalf("exit %d, stderr %q", code, errb.String())
	}
}

func TestParsePress(t *testing.T) {
	p, err := parsePress("pane_button:vote:choice:a|b|c")
	if err != nil || p.target != "vote" || p.button != "choice" || len(p.values) != 3 {
		t.Fatalf("%+v %v", p, err)
	}
	if p, err := parsePress("interact:button"); err != nil || p.target != "button" {
		t.Fatalf("%+v %v", p, err)
	}
	for _, bad := range []string{"", "interact", "interact:", "wave:x", "pane_button:vote", "pane_button::x"} {
		if _, err := parsePress(bad); err == nil {
			t.Errorf("%q accepted", bad)
		}
	}
}

func TestLogicReport(t *testing.T) {
	a := &bot{}
	a.logicBytes.Store(10 * 1024)
	a.logicStates.Store(30)
	a.presses.Store(4)
	r := report([]*bot{a}, 10*time.Second)
	if r.MaxLogicKBps != 1 || r.LogicStates != 30 || r.Presses != 4 {
		t.Fatalf("report %+v", r)
	}
}
