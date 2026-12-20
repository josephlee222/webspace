package logic

import (
	"bytes"
	"flag"
	"os"
	"path/filepath"
	"testing"
)

var update = flag.Bool("update", false, "rewrite golden files")

// TestScripts plays testdata/*/script.json and compares the output with
// script.expected next to it (go test -run Scripts -update rewrites them).
func TestScripts(t *testing.T) {
	for _, name := range []string{"demo", "npcs", "plots", "canvas"} {
		t.Run(name, func(t *testing.T) { playScript(t, filepath.Join("testdata", name)) })
	}
}

func playScript(t *testing.T, dir string) {
	p, problems := Load(os.DirFS(dir), "logic.json")
	if len(problems) > 0 {
		t.Fatalf("problems: %v", problems)
	}
	script, err := os.ReadFile(filepath.Join(dir, "script.json"))
	if err != nil {
		t.Fatal(err)
	}
	var out bytes.Buffer
	fails, err := RunScript(p, script, &out)
	if err != nil {
		t.Fatal(err)
	}
	if fails != 0 {
		t.Errorf("%d failures:\n%s", fails, out.String())
	}
	golden := filepath.Join(dir, "script.expected")
	if *update {
		if err := os.WriteFile(golden, out.Bytes(), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	want, err := os.ReadFile(golden)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(out.Bytes(), want) {
		t.Errorf("output differs from %s (run with -update after checking):\n%s", golden, out.String())
	}
}
