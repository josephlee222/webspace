package logic

import (
	"bytes"
	"flag"
	"os"
	"path/filepath"
	"testing"
)

var update = flag.Bool("update", false, "rewrite golden files")

// TestDemoScript plays testdata/demo/script.json and compares the output
// with testdata/demo/script.expected (go test -run DemoScript -update rewrites it).
func TestDemoScript(t *testing.T) {
	dir := filepath.Join("testdata", "demo")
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
