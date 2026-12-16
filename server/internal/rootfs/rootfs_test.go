package rootfs

import (
	"errors"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"testing"
)

func TestReadsInsideAndRefusesEscapes(t *testing.T) {
	base := t.TempDir()
	dir := filepath.Join(base, "space")
	if err := os.MkdirAll(filepath.Join(dir, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "sub", "a.txt"), []byte("hello"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(base, "secret.txt"), []byte("no"), 0o644); err != nil {
		t.Fatal(err)
	}
	d := Dir(dir)
	if err := d.Check(); err != nil {
		t.Fatal(err)
	}
	if b, err := d.ReadFile("sub/a.txt"); err != nil || string(b) != "hello" {
		t.Fatalf("ReadFile: %q %v", b, err)
	}
	if fi, err := d.Stat("sub/a.txt"); err != nil || fi.Size() != 5 {
		t.Fatalf("Stat: %v", err)
	}
	f, err := d.Open("sub/a.txt")
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := f.(io.Seeker); !ok {
		t.Error("file does not seek")
	}
	f.Close()

	for _, name := range []string{"../secret.txt", "/secret.txt", "sub/../../secret.txt"} {
		if _, err := d.Open(name); !errors.Is(err, fs.ErrInvalid) {
			t.Errorf("Open(%q) = %v, want ErrInvalid", name, err)
		}
	}
	if err := os.Symlink(filepath.Join(base, "secret.txt"), filepath.Join(dir, "link.txt")); err == nil {
		if _, err := d.ReadFile("link.txt"); err == nil {
			t.Error("symlink escaped the folder")
		}
	}
}

// The point of the package: nothing stays open, so the folder can be
// removed (Windows refuses while a handle is held).
func TestFolderCanBeRemovedAfterUse(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "space")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "a.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	d := Dir(dir)
	if _, err := d.ReadFile("a.txt"); err != nil {
		t.Fatal(err)
	}
	if _, err := d.Stat("a.txt"); err != nil {
		t.Fatal(err)
	}
	if err := os.RemoveAll(dir); err != nil {
		t.Fatalf("remove after use: %v", err)
	}
	if err := d.Check(); err == nil {
		t.Error("Check passed for a removed folder")
	}
}
