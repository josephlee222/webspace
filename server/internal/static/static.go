// Package static serves space folders as static files.
//
// It is the base layer of wsd: later milestones add manifest negotiation
// (M2) and immutable caching for hashed assets. Rules enforced here:
//   - no directory listings,
//   - no dotfiles or dot-directories (".git", ".env", ...),
//   - no escape from the root, including through symlinks (os.Root),
//   - correct content types for space assets (.glb, .ktx2, ...),
//   - ETag + Last-Modified so clients revalidate cheaply.
package static

import (
	"fmt"
	"io/fs"
	"mime"
	"net/http"
	"os"
	"path"
	"strings"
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

// Handler serves files from one root directory.
type Handler struct {
	root *os.Root
	fsys fs.FS
}

// New opens dir as the root to serve. The caller must Close the handler.
func New(dir string) (*Handler, error) {
	root, err := os.OpenRoot(dir)
	if err != nil {
		return nil, fmt.Errorf("static: open root %q: %w", dir, err)
	}
	return &Handler{root: root, fsys: root.FS()}, nil
}

// FromRoot serves an already open root. The caller keeps ownership of root
// and must not call Close on the returned handler.
func FromRoot(root *os.Root) *Handler {
	return &Handler{root: root, fsys: root.FS()}
}

// Close releases the root directory.
func (h *Handler) Close() error { return h.root.Close() }

// ServeHTTP implements http.Handler.
func (h *Handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.Header().Set("Allow", "GET, HEAD")
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}

	name, ok := cleanName(r.URL.Path)
	if !ok {
		http.NotFound(w, r)
		return
	}

	f, err := h.fsys.Open(name)
	if err != nil {
		// Missing files, permission errors and paths that escape the root
		// (os.Root refuses symlinks pointing outside) all look like 404s,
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
	w.Header().Set("ETag", fmt.Sprintf(`W/"%x-%x"`, info.Size(), info.ModTime().UnixNano()))
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if typ := mime.TypeByExtension(path.Ext(name)); typ != "" {
		w.Header().Set("Content-Type", typ)
	}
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
		if strings.HasPrefix(part, ".") {
			return "", false
		}
	}
	if !fs.ValidPath(name) {
		return "", false
	}
	return name, true
}
