package atomicfile

import (
	"errors"
	"io"
	"os"
	"path/filepath"
	"testing"
)

func TestWriteReplacesOrLeavesTheFile(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "a.json")
	for _, text := range []string{"one", "two"} {
		if err := WriteBytes(path, []byte(text)); err != nil {
			t.Fatal(err)
		}
		if b, _ := os.ReadFile(path); string(b) != text {
			t.Fatalf("holds %q, want %q", b, text)
		}
	}
	full := errors.New("disk full")
	err := Write(path, func(w io.Writer) error {
		_, _ = w.Write([]byte("ha"))
		return full
	})
	if b, _ := os.ReadFile(path); !errors.Is(err, full) || string(b) != "two" {
		t.Errorf("after a failure: %q, %v", b, err)
	}
	if ents, _ := os.ReadDir(dir); len(ents) != 1 {
		t.Errorf("left %v behind", ents)
	}
	if err := WriteBytes(filepath.Join(dir, "none", "b"), nil); err == nil {
		t.Error("wrote into a folder that does not exist")
	}
}
