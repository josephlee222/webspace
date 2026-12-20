// Package static serves space folders as static files.
//
// It is the base layer of wsd: later milestones add manifest negotiation
// (M2) and immutable caching for hashed assets. Rules enforced here:
//   - no directory listings,
//   - no dotfiles or dot-directories (".git", ".env", ...),
//   - no escape from the root, including through symlinks (os.Root),
//   - no path part with ':' (Windows alternate data streams),
//   - optional server-only top-level folders (Hide), such as a space's logic/,
//   - correct content types for space assets (.glb, .ktx2, ...),
//   - ETag + Last-Modified so clients revalidate cheaply,
//   - gzip for big models and JSON when the client asks (gzip.go).
package static

import (
	"bytes"
	"fmt"
	"io"
	"io/fs"
	"mime"
	"net/http"
	"path"
	"slices"
	"strings"

	"github.com/josephlee222/webspace/server/internal/rootfs"
)

func init() {
	// Space asset types that Go's mime table does not know on every OS.
	for ext, typ := range map[string]string{
		".glb":  "model/gltf-binary",
		".gltf": "model/gltf+json",
		".ktx2": "image/ktx2",
		".json": "application/json",
		".webp": "image/webp",
		".ogg":  "audio/ogg",
		".wasm": "application/wasm",
	} {
		_ = mime.AddExtensionType(ext, typ)
	}
}

// Author files are a space's sources, kept next to what it serves: never
// served, so hosting straight from a source folder publishes nothing an
// author did not mean to (generator scripts can hold a quiz's answers).
var (
	authorExts  = []string{".py", ".pyc", ".vox", ".blend", ".blend1", ".md"}
	authorNames = []string{"voxspace.json", "__pycache__"}
)

// BlueprintDir is the folder of a space's blueprints: .vox files directly
// in it are public (apps draw a canvas's blueprint outline from them, 0.4.0
// M20-C), unlike every other .vox.
const BlueprintDir = "blueprints"

// AuthorFile reports whether the path (slash-separated, inside a space
// folder) is or lies in an author file. Like Hidden, it reads names the way
// Windows and macOS file systems do: case-insensitive, trailing dots and
// spaces dropped.
func AuthorFile(p string) bool {
	parts := strings.Split(p, "/")
	for i, part := range parts {
		part = strings.ToLower(strings.TrimRight(part, ". "))
		if i == len(parts)-1 && i > 0 && strings.HasSuffix(part, ".vox") &&
			strings.ToLower(strings.TrimRight(parts[i-1], ". ")) == BlueprintDir {
			continue // a blueprint
		}
		if slices.Contains(authorNames, part) {
			return true
		}
		for _, ext := range authorExts {
			if strings.HasSuffix(part, ext) {
				return true
			}
		}
	}
	return false
}

// Handler serves files from one folder.
type Handler struct {
	fsys   fs.FS
	hidden []string
	id     uint64 // names this handler's files in the shared gzip cache
}

// Hide makes the top-level folders names (lower case) answer 404, however
// the request spells them: "Logic", "logic." and "logic " all name the same
// folder on Windows and macOS file systems.
func (h *Handler) Hide(names ...string) *Handler {
	h.hidden = append(h.hidden, names...)
	return h
}

// Hidden reports whether the URL path p is inside a hidden folder.
func (h *Handler) Hidden(p string) bool {
	if len(h.hidden) == 0 {
		return false
	}
	name, ok := cleanName(p)
	if !ok {
		return true
	}
	first, _, _ := strings.Cut(name, "/")
	first = strings.ToLower(strings.TrimRight(first, ". "))
	for _, hd := range h.hidden {
		if first == hd {
			return true
		}
	}
	return false
}

// New serves dir. Files are opened per request through rootfs, so nothing
// escapes dir and the folder is never held open between requests.
func New(dir string) (*Handler, error) {
	d := rootfs.Dir(dir)
	if err := d.Check(); err != nil {
		return nil, fmt.Errorf("static: open root %q: %w", dir, err)
	}
	return &Handler{fsys: d, id: handlerIDs.Add(1)}, nil
}

// FromFS serves fsys. Its files must implement io.Seeker.
func FromFS(fsys fs.FS) *Handler {
	return &Handler{fsys: fsys, id: handlerIDs.Add(1)}
}

// Close is kept for callers that defer it; the handler holds nothing open.
func (h *Handler) Close() error { return nil }

// ServeHTTP implements http.Handler.
func (h *Handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.Header().Set("Allow", "GET, HEAD")
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}

	name, ok := cleanName(r.URL.Path)
	if !ok || h.Hidden(r.URL.Path) || AuthorFile(name) {
		http.NotFound(w, r)
		return
	}

	f, err := h.fsys.Open(name)
	if err != nil {
		// Missing files, permission errors and paths that escape the root
		// (rootfs refuses symlinks pointing outside) all look like 404s,
		// so nothing about the host file system leaks to clients.
		http.NotFound(w, r)
		return
	}
	defer f.Close()

	info, err := f.Stat()
	if err != nil || info.IsDir() || !info.Mode().IsRegular() {
		http.NotFound(w, r)
		return
	}

	rs, ok := f.(interface {
		Read([]byte) (int, error)
		Seek(int64, int) (int64, error)
	})
	if !ok {
		http.Error(w, "internal error", http.StatusInternalServerError)
		return
	}

	// Weak ETag from size and modification time: cheap, no hashing on the hot path.
	etag := fmt.Sprintf(`W/"%x-%x"`, info.Size(), info.ModTime().UnixNano())
	hd := w.Header()
	hd.Set("X-Content-Type-Options", "nosniff")
	ext := strings.ToLower(path.Ext(name))
	if typ := mime.TypeByExtension(ext); typ != "" {
		hd.Set("Content-Type", typ)
	}
	if gzipTypes[ext] && info.Size() >= gzipMinBytes && info.Size() <= gzipMaxBytes {
		hd.Add("Vary", "Accept-Encoding")
		if r.Header.Get("Range") == "" && AcceptsGzip(r.Header.Get("Accept-Encoding")) {
			key := gzipKey{h.id, name, info.Size(), info.ModTime().UnixNano()}
			body := sharedGzip.get(key, func() (io.ReadCloser, error) { return h.fsys.Open(name) })
			if body != nil {
				hd.Set("ETag", strings.TrimSuffix(etag, `"`)+`-gz"`)
				hd.Set("Content-Encoding", "gzip")
				http.ServeContent(w, r, info.Name(), info.ModTime(), bytes.NewReader(body))
				return
			}
		}
	}
	hd.Set("ETag", etag)
	http.ServeContent(w, r, info.Name(), info.ModTime(), rs)
}

// cleanName turns a URL path into an fs.FS name, rejecting dotfiles.
func cleanName(urlPath string) (string, bool) {
	p := path.Clean("/" + urlPath)
	name := strings.TrimPrefix(p, "/")
	if name == "" {
		return "", false
	}
	for _, part := range strings.Split(name, "/") {
		if strings.HasPrefix(part, ".") || strings.Contains(part, ":") {
			return "", false
		}
	}
	if !fs.ValidPath(name) {
		return "", false
	}
	return name, true
}
