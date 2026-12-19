package store

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func stores(t *testing.T) map[string]func() Store {
	dir := t.TempDir()
	n := 0
	return map[string]func() Store{
		"memory": func() Store { return NewMemory() },
		"bolt": func() Store {
			n++
			s, err := Open(filepath.Join(dir, "sub", string(rune('a'+n))+".db"), false)
			if err != nil {
				t.Fatal(err)
			}
			return s
		},
	}
}

func TestStoreBasics(t *testing.T) {
	for name, mk := range stores(t) {
		t.Run(name, func(t *testing.T) {
			s := mk()
			defer s.Close()
			if v, err := s.Get("a"); v != nil || err != nil {
				t.Fatalf("missing key: %q %v", v, err)
			}
			err := s.Batch([]Op{Put("p/1", []byte("one")), Put("p/2", []byte("two")), Put("q/1", []byte("x")),
				Put("p/3", nil), Delete("p/3")})
			if err != nil {
				t.Fatal(err)
			}
			if v, _ := s.Get("p/2"); string(v) != "two" {
				t.Fatalf("get p/2 = %q", v)
			}
			if v, err := s.Get("p/3"); v != nil || err != nil {
				t.Fatalf("deleted key: %q %v", v, err)
			}
			var keys []string
			if err := s.Scan("p/", func(k string, v []byte) error { keys = append(keys, k+"="+string(v)); return nil }); err != nil {
				t.Fatal(err)
			}
			if len(keys) != 2 || keys[0] != "p/1=one" || keys[1] != "p/2=two" {
				t.Fatalf("scan = %v", keys)
			}
			stop := errors.New("stop")
			if err := s.Scan("", func(string, []byte) error { return stop }); err != stop {
				t.Fatalf("scan error = %v", err)
			}
			if err := s.Batch([]Op{Put("", []byte("x"))}); err != ErrEmptyKey {
				t.Fatalf("empty key = %v", err)
			}
			if s.Size() <= 0 {
				t.Fatal("size is 0")
			}
			var buf bytes.Buffer
			if err := s.Backup(&buf); err != nil || buf.Len() == 0 {
				t.Fatalf("backup: %v, %d bytes", err, buf.Len())
			}
			s.Close()
			if _, err := s.Get("p/1"); err != ErrClosed {
				t.Fatalf("after close = %v", err)
			}
		})
	}
}

// A backup is a store file that Open reads as it is.
func TestBoltBackupOpens(t *testing.T) {
	dir := t.TempDir()
	s, err := Open(filepath.Join(dir, "live.db"), false)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if err := s.Batch([]Op{Put("k", []byte("v"))}); err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	if err := s.Backup(&buf); err != nil {
		t.Fatal(err)
	}
	copyPath := filepath.Join(dir, "copy.db")
	if err := os.WriteFile(copyPath, buf.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
	c, err := Open(copyPath, true)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	if v, _ := c.Get("k"); string(v) != "v" {
		t.Fatalf("copy has %q", v)
	}
}

// Data survives closing and opening the file again.
func TestBoltReopen(t *testing.T) {
	p := filepath.Join(t.TempDir(), "a.db")
	s, err := Open(p, false)
	if err != nil {
		t.Fatal(err)
	}
	if err := s.Batch([]Op{Put("k", []byte("v"))}); err != nil {
		t.Fatal(err)
	}
	s.Close()
	s, err = Open(p, false)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if v, _ := s.Get("k"); string(v) != "v" {
		t.Fatalf("after reopen %q", v)
	}
	if _, err := Open(filepath.Join(t.TempDir(), "missing.db"), true); err == nil {
		t.Fatal("read-only open of a missing file worked")
	}
}
