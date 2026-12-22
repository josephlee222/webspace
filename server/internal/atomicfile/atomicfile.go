// Package atomicfile replaces files in one step, so a reader, a crash or a
// full disk never leaves half a file under the name.
package atomicfile

import (
	"io"
	"os"
	"path/filepath"
)

// Write replaces path with what fn writes: into a temporary file beside it,
// saved to disk and renamed over it. When anything fails path stays as it
// was. Only wsd's own user can read the file.
func Write(path string, fn func(io.Writer) error) error {
	tmp, err := os.CreateTemp(filepath.Dir(path), ".tmp-*")
	if err != nil {
		return err
	}
	err = fn(tmp)
	if err == nil {
		err = tmp.Sync()
	}
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = os.Rename(tmp.Name(), path)
	}
	if err != nil {
		os.Remove(tmp.Name())
	}
	return err
}

// WriteBytes replaces path with b.
func WriteBytes(path string, b []byte) error {
	return Write(path, func(w io.Writer) error {
		_, err := w.Write(b)
		return err
	})
}
