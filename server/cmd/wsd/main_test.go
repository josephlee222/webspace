package main

import (
	"bytes"
	"strings"
	"testing"
)

func TestVersionCommand(t *testing.T) {
	var out, errb bytes.Buffer
	if code := run([]string{"version"}, &out, &errb); code != 0 {
		t.Fatalf("exit %d, stderr %q", code, errb.String())
	}
	if !strings.HasPrefix(out.String(), "wsd ") {
		t.Errorf("output %q", out.String())
	}
}

func TestUnknownCommand(t *testing.T) {
	var out, errb bytes.Buffer
	if code := run([]string{"nope"}, &out, &errb); code != 2 {
		t.Fatalf("exit %d, want 2", code)
	}
}

func TestServeMissingDirFails(t *testing.T) {
	var out, errb bytes.Buffer
	if code := run([]string{"serve", "--dir", t.TempDir() + "/missing", "--listen", "127.0.0.1:0"}, &out, &errb); code != 1 {
		t.Fatalf("exit %d, want 1", code)
	}
}
