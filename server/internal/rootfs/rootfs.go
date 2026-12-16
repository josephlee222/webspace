// Package rootfs reads files inside one folder without keeping the folder
// open.
//
// os.Root keeps a handle on its directory for as long as it lives. On Windows
// that handle stops anyone from deleting or renaming the folder, so an
// operator could not remove a space while wsd runs. Dir opens the root for
// each call instead: it keeps os.Root's guarantee that no path (including a
// symlink) escapes the folder, and costs one extra directory open per call,
// which is small next to serving the file.
package rootfs

import (
	"io/fs"
	"os"
)

// Dir is a folder path. Names passed to its methods use forward slashes and
// must be valid fs paths ("a/b.glb", never "../x" or "/x").
type Dir string

var (
	_ fs.FS         = Dir("")
	_ fs.StatFS     = Dir("")
	_ fs.ReadFileFS = Dir("")
)

// Open opens a file inside the folder. The returned *os.File seeks, so
// http.ServeContent can serve ranges from it.
func (d Dir) Open(name string) (fs.File, error) {
	if !fs.ValidPath(name) {
		return nil, &fs.PathError{Op: "open", Path: name, Err: fs.ErrInvalid}
	}
	f, err := os.OpenInRoot(string(d), name)
	if err != nil {
		return nil, err
	}
	return f, nil
}

// Stat describes a file inside the folder.
func (d Dir) Stat(name string) (fs.FileInfo, error) {
	if !fs.ValidPath(name) {
		return nil, &fs.PathError{Op: "stat", Path: name, Err: fs.ErrInvalid}
	}
	r, err := os.OpenRoot(string(d))
	if err != nil {
		return nil, err
	}
	defer r.Close()
	return r.Stat(name)
}

// ReadFile reads a whole file inside the folder.
func (d Dir) ReadFile(name string) ([]byte, error) {
	if !fs.ValidPath(name) {
		return nil, &fs.PathError{Op: "readfile", Path: name, Err: fs.ErrInvalid}
	}
	r, err := os.OpenRoot(string(d))
	if err != nil {
		return nil, err
	}
	defer r.Close()
	return r.ReadFile(name)
}

// Check reports an error unless d is an existing directory.
func (d Dir) Check() error {
	fi, err := os.Stat(string(d))
	if err != nil {
		return err
	}
	if !fi.IsDir() {
		return &fs.PathError{Op: "open", Path: string(d), Err: fs.ErrInvalid}
	}
	return nil
}
