package creator

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"path"
	"path/filepath"
	"sort"
	"strings"
)

// Source limits. The byte limit per space is [creator] source_mb.
const (
	MaxFiles    = 4096 // files in one source
	MaxPathLen  = 200
	MaxDepth    = 8
	MaxManifest = 1 << 20 // the JSON of one upload manifest
	SourceRoot  = "voxspace.json"
)

// sourceExts are the files a voxel space source may hold: its JSON (the
// source, rules, panes, data), .vox layers, props and sets, pictures for
// panes, sounds and avatars. Nothing runs, and nothing else is accepted.
var sourceExts = map[string]bool{
	".json": true, ".vox": true, ".png": true, ".jpg": true, ".jpeg": true, ".webp": true,
	".wav": true, ".ogg": true, ".mp3": true, ".glb": true, ".vrm": true, ".txt": true, ".md": true,
}

// File is one file of a source: its path in the folder, its SHA-256 (hex)
// and its size.
type File struct {
	Path string `json:"path"`
	SHA  string `json:"sha256"`
	Size int64  `json:"size"`
}

// Manifest is a source: every file, sorted by path.
type Manifest []File

// Bytes is the source's size.
func (m Manifest) Bytes() int64 {
	var n int64
	for _, f := range m {
		n += f.Size
	}
	return n
}

// Hash names the whole source, so a draft and a revision built from the
// same files say so.
func (m Manifest) Hash() string {
	h := sha256.New()
	for _, f := range m {
		fmt.Fprintf(h, "%s\x00%s\x00%d\n", f.Path, f.SHA, f.Size)
	}
	return hex.EncodeToString(h.Sum(nil))
}

// CheckPath reports whether p may be a file of a source: a relative,
// slash-separated path of short names made of letters, digits, '.', '_' and
// '-', no name starting with a dot, and one of the source extensions. The
// same rule holds on Windows, macOS and Linux, so names never clash by case
// or reach outside the folder.
func CheckPath(p string) error {
	if p == "" || len(p) > MaxPathLen {
		return fmt.Errorf("%q: a path is 1 to %d characters", trim(p), MaxPathLen)
	}
	segs := strings.Split(p, "/")
	if len(segs) > MaxDepth {
		return fmt.Errorf("%q: at most %d folders deep", p, MaxDepth)
	}
	for _, s := range segs {
		if s == "" || s[0] == '.' || len(s) > 64 {
			return fmt.Errorf("%q: empty, dot or overlong name", p)
		}
		for _, c := range s {
			ok := c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '.' || c == '_' || c == '-'
			if !ok {
				return fmt.Errorf("%q: names use letters, digits, '.', '_' and '-'", p)
			}
		}
	}
	if !sourceExts[strings.ToLower(path.Ext(p))] {
		return fmt.Errorf("%q: not a file a voxel space source holds", p)
	}
	return nil
}

func trim(s string) string {
	if len(s) > 40 {
		return s[:40] + "…"
	}
	return s
}

func validSHA(s string) bool {
	if len(s) != 64 {
		return false
	}
	for _, c := range s {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

// ParseManifest reads an upload manifest, {"files": [{path, sha256, size}]},
// and checks it: valid paths without case clashes, lower-case SHA-256,
// sizes within maxBytes in all, a voxspace.json at the top.
func ParseManifest(data []byte, maxBytes int64) (Manifest, error) {
	if len(data) > MaxManifest {
		return nil, errors.New("the manifest is too big")
	}
	var doc struct {
		Files []File `json:"files"`
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&doc); err != nil {
		return nil, fmt.Errorf("the manifest must be {\"files\": [{\"path\", \"sha256\", \"size\"}]}: %v", err)
	}
	return checkFiles(doc.Files, maxBytes)
}

func checkFiles(files []File, maxBytes int64) (Manifest, error) {
	if len(files) == 0 {
		return nil, errors.New("a source has at least voxspace.json")
	}
	if len(files) > MaxFiles {
		return nil, fmt.Errorf("a source has at most %d files", MaxFiles)
	}
	seen := map[string]bool{}
	var total int64
	root := false
	for _, f := range files {
		if err := CheckPath(f.Path); err != nil {
			return nil, err
		}
		low := strings.ToLower(f.Path)
		if seen[low] {
			return nil, fmt.Errorf("%q is listed twice (names differ only in case?)", f.Path)
		}
		seen[low] = true
		if !validSHA(f.SHA) {
			return nil, fmt.Errorf("%q: sha256 must be 64 lower-case hex digits", f.Path)
		}
		if f.Size < 0 || f.Size > maxBytes {
			return nil, fmt.Errorf("%q: size must be 0 to %d bytes", f.Path, maxBytes)
		}
		total += f.Size
		if total > maxBytes {
			return nil, fmt.Errorf("the source is bigger than %d MB", maxBytes>>20)
		}
		root = root || f.Path == SourceRoot
	}
	if !root {
		return nil, errors.New("a source has voxspace.json at its top")
	}
	m := append(Manifest(nil), files...)
	sort.Slice(m, func(i, j int) bool { return m[i].Path < m[j].Path })
	// A file and a folder of the same name can't both exist on disk.
	for i := 1; i < len(m); i++ {
		if strings.HasPrefix(strings.ToLower(m[i].Path), strings.ToLower(m[i-1].Path)+"/") {
			return nil, fmt.Errorf("%q is both a file and a folder", m[i-1].Path)
		}
	}
	for _, f := range m {
		dir := path.Dir(f.Path)
		for dir != "." {
			if seen[strings.ToLower(dir)] {
				return nil, fmt.Errorf("%q is both a file and a folder", dir)
			}
			dir = path.Dir(dir)
		}
	}
	return m, nil
}

// ReadZip unpacks a zipped voxel space folder into blobs, without touching
// the disk: entries are checked for paths, links and sizes, and their real
// sizes are counted as they are read (a header can lie). A zip of a folder
// (every entry under one top folder) loses that folder. put stores a blob.
func ReadZip(data []byte, maxBytes int64, put func(sha string, b []byte) error) (Manifest, error) {
	zr, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return nil, fmt.Errorf("not a zip file: %v", err)
	}
	if len(zr.File) > 2*MaxFiles {
		return nil, fmt.Errorf("a source has at most %d files", MaxFiles)
	}
	var names []string
	for _, zf := range zr.File {
		if t := zf.Mode().Type(); t != 0 && t != fs.ModeDir {
			return nil, fmt.Errorf("%q: links and special files are not allowed", trim(zf.Name))
		}
		if !zf.Mode().IsDir() && !strings.HasSuffix(zf.Name, "/") {
			names = append(names, zf.Name)
		}
	}
	strip := commonTop(names)
	var files []File
	var total int64
	for _, zf := range zr.File {
		if zf.Mode().IsDir() || strings.HasSuffix(zf.Name, "/") {
			continue
		}
		name := strings.TrimPrefix(zf.Name, strip)
		if strings.Contains(name, "\\") {
			return nil, fmt.Errorf("%q: use / in paths", trim(zf.Name))
		}
		if skipped(name) {
			continue // __MACOSX, .DS_Store, Thumbs.db: what zip tools add
		}
		if err := CheckPath(name); err != nil {
			return nil, err
		}
		rc, err := zf.Open()
		if err != nil {
			return nil, fmt.Errorf("%q: %v", name, err)
		}
		b, err := io.ReadAll(io.LimitReader(rc, maxBytes-total+1))
		rc.Close()
		if err != nil {
			return nil, fmt.Errorf("%q: %v", name, err)
		}
		total += int64(len(b))
		if total > maxBytes {
			return nil, fmt.Errorf("the source is bigger than %d MB", maxBytes>>20)
		}
		sum := sha256.Sum256(b)
		sha := hex.EncodeToString(sum[:])
		if err := put(sha, b); err != nil {
			return nil, err
		}
		files = append(files, File{Path: name, SHA: sha, Size: int64(len(b))})
	}
	return checkFiles(files, maxBytes)
}

// skipped reports the clutter zip tools add, which never counts as source.
func skipped(name string) bool {
	base := path.Base(name)
	return strings.HasPrefix(name, "__MACOSX/") || base == ".DS_Store" || base == "Thumbs.db" || base == "desktop.ini"
}

// commonTop is "folder/" when every name is under that one top folder.
func commonTop(names []string) string {
	if len(names) == 0 {
		return ""
	}
	top, _, ok := strings.Cut(names[0], "/")
	if !ok {
		return ""
	}
	for _, n := range names {
		if skipped(n) {
			continue
		}
		t, _, ok := strings.Cut(n, "/")
		if !ok || t != top {
			return ""
		}
	}
	return top + "/"
}

// WriteZip writes a source as a zip, its files at the top, for Download
// source. get reads a blob.
func WriteZip(w io.Writer, m Manifest, get func(sha string) ([]byte, error)) error {
	zw := zip.NewWriter(w)
	for _, f := range m {
		b, err := get(f.SHA)
		if err != nil {
			return fmt.Errorf("%s: %w", f.Path, err)
		}
		fw, err := zw.CreateHeader(&zip.FileHeader{Name: f.Path, Method: zip.Deflate})
		if err != nil {
			return err
		}
		if _, err := fw.Write(b); err != nil {
			return err
		}
	}
	return zw.Close()
}

// walkFiles calls fn with the slash path and size of every regular file
// under dir.
func walkFiles(dir string, fn func(rel string, size int64)) error {
	return filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
		if err != nil || !d.Type().IsRegular() {
			return err
		}
		fi, err := d.Info()
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(dir, p)
		fn(filepath.ToSlash(rel), fi.Size())
		return nil
	})
}
