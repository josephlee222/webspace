package main

import (
	"bytes"
	"os"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/testspace"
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

func TestValidateCommand(t *testing.T) {
	var out, errb bytes.Buffer
	if code := run([]string{"validate"}, &out, &errb); code != 2 {
		t.Fatalf("no args: exit %d, want 2", code)
	}
	dir := t.TempDir()
	if code := run([]string{"validate", dir}, &out, &errb); code != 1 {
		t.Fatalf("empty folder: exit %d, want 1", code)
	}
	if !strings.Contains(errb.String(), "space.json") {
		t.Errorf("stderr %q", errb.String())
	}
}

func TestServeBadConfigFails(t *testing.T) {
	var out, errb bytes.Buffer
	cfg := t.TempDir() + "/wsd.toml"
	if err := os.WriteFile(cfg, []byte("bogus = 1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if code := run([]string{"serve", "--config", cfg, "--listen", "127.0.0.1:0"}, &out, &errb); code != 1 {
		t.Fatalf("exit %d, want 1", code)
	}
	if !strings.Contains(errb.String(), "unknown keys") {
		t.Errorf("stderr %q", errb.String())
	}
}

func TestValidatePrintsBudgets(t *testing.T) {
	dir := t.TempDir()
	testspace.Space(t, dir, "s", "S")
	var out, errb bytes.Buffer
	if code := run([]string{"validate", dir + "/s"}, &out, &errb); code != 0 {
		t.Fatalf("exit %d: %s", code, errb.String())
	}
	if !strings.Contains(out.String(), "triangles 0/300000") {
		t.Errorf("stdout %q", out.String())
	}
}
