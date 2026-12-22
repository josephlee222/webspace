// Package webapp serves the app for browsers, built into wsd so that a page
// and its server are always the same version.
//
//	GET /_play/plaza          the page that runs the app and opens /plaza
//	GET /_play/<build>/<file> its files; the build names their content, so
//	                          browsers keep them for good
//
// `python tools/build.py web` exports the app and packs it into app/, which
// this package embeds. A wsd built without that step has no browser app: its
// pages only offer the installed one.
//
// Browsers give the app the shared memory its threads need only on a page that
// is isolated from other sites, so everything here says so in its headers.
package webapp

import (
	"bytes"
	"crypto/sha256"
	"embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"html/template"
	"io"
	"io/fs"
	"net/http"
	"strconv"
	"strings"

	"github.com/andybalholm/brotli"

	"github.com/josephlee222/webspace/server/internal/static"
)

// Path is where the app's page and files live.
const Path = "/_play"

// PackName is the list of files `build.py web` writes next to them.
const PackName = "pack.json"

//go:embed all:app
var embedded embed.FS

//go:embed page
var pageFiles embed.FS

// ErrNone says this wsd was built without the browser app.
var ErrNone = errors.New("this wsd was built without the browser app")

// pack is pack.json.
type pack struct {
	Version string `json:"version"`
	// Config is what Godot's export page starts the engine with.
	Config json.RawMessage `json:"config"`
	Files  map[string]struct {
		Type string `json:"type"`
		Size int64  `json:"size"` // unpacked
		Hash string `json:"sha256"`
		// Brotli: the file is kept compressed, as <name>.br.
		Brotli bool `json:"brotli"`
	} `json:"files"`
}

type file struct {
	fsys   fs.FS
	name   string // in fsys
	mime   string
	size   int64 // unpacked
	stored int64 // as kept: compressed when brotli
	brotli bool
}

// App is one build of the app.
type App struct {
	version string
	build   string
	config  json.RawMessage
	files   map[string]file
	page    *template.Template
}

// Embedded is the app built into this wsd, or ErrNone.
func Embedded() (*App, error) {
	sub, err := fs.Sub(embedded, "app")
	if err != nil {
		return nil, err
	}
	return Load(sub)
}

// Load reads a packed app from fsys.
func Load(fsys fs.FS) (*App, error) {
	list, err := fs.ReadFile(fsys, PackName)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, ErrNone
	} else if err != nil {
		return nil, err
	}
	var p pack
	if err := json.Unmarshal(list, &p); err != nil {
		return nil, fmt.Errorf("%s: %w", PackName, err)
	}
	a := &App{version: p.Version, config: p.Config, files: map[string]file{}}
	build := sha256.New()
	build.Write(list) // has every file's hash
	for name, f := range p.Files {
		from := name
		if f.Brotli {
			from += ".br"
		}
		info, err := fs.Stat(fsys, from)
		if err != nil {
			return nil, err
		}
		a.files[name] = file{fsys: fsys, name: from, mime: f.Type, size: f.Size, stored: info.Size(), brotli: f.Brotli}
	}
	for _, own := range []struct{ name, mime string }{
		{"play.css", "text/css; charset=utf-8"}, {"play.js", "text/javascript; charset=utf-8"},
	} {
		from := "page/" + own.name
		body, err := pageFiles.ReadFile(from)
		if err != nil {
			return nil, err
		}
		build.Write(body)
		a.files[own.name] = file{fsys: pageFiles, name: from, mime: own.mime,
			size: int64(len(body)), stored: int64(len(body))}
	}
	a.build = hex.EncodeToString(build.Sum(nil))[:16]
	a.page, err = template.ParseFS(pageFiles, "page/play.html")
	return a, err
}

// Version is the app's version, as the installed app has one.
func (a *App) Version() string { return a.version }

// Bytes is how much a first visit downloads.
func (a *App) Bytes() int64 {
	var n int64
	for _, f := range a.files {
		n += f.stored
	}
	return n
}

// Space is what the page says about the space it opens.
type Space struct {
	Path, Title, Image string
	Deep               template.URL // the same space in the installed app
	AppURL             string       // where to get that
}

// ServePage answers with the page that runs the app and opens sp.
func (a *App) ServePage(w http.ResponseWriter, sp Space) {
	start, err := json.Marshal(struct {
		Play   string          `json:"play"`
		Space  string          `json:"space"`
		Config json.RawMessage `json:"config"`
	}{Path, sp.Path, a.config})
	var b bytes.Buffer
	if err == nil {
		err = a.page.Execute(&b, map[string]any{
			"Space": sp, "Base": a.base(), "Start": template.JS(start), //nolint:gosec // json.Marshal escapes <, > and &
		})
	}
	if err != nil {
		http.Error(w, "internal error", http.StatusInternalServerError)
		return
	}
	h := w.Header()
	isolate(h)
	h.Set("Content-Type", "text/html; charset=utf-8")
	h.Set("Cache-Control", "no-cache") // names the build, so an updated server is noticed at once
	h.Set("Content-Security-Policy", policy)
	_, _ = w.Write(b.Bytes())
}

// policy lets the page run only this server's own scripts. The engine's
// native parts are WebAssembly with small JavaScript functions in them, which
// needs 'unsafe-eval'; the app's network worker starts from a blob. Spaces
// may keep models and pictures on other hosts.
const policy = "default-src 'none'; script-src 'self' 'unsafe-eval' blob:; worker-src 'self' blob:; " +
	"connect-src 'self' https: http: wss: ws: blob: data:; img-src 'self' blob: data:; media-src 'self' blob: data:; " +
	"style-src 'self' 'unsafe-inline'; base-uri 'self'; form-action 'none'; frame-ancestors 'self'"

func isolate(h http.Header) {
	h.Set("Cross-Origin-Opener-Policy", "same-origin")
	h.Set("Cross-Origin-Embedder-Policy", "require-corp")
	h.Set("Cross-Origin-Resource-Policy", "same-origin")
	h.Set("X-Content-Type-Options", "nosniff")
}

// base is where this build's files are.
func (a *App) base() string { return Path + "/" + a.build + "/" }

// ServeFile answers a request for one of the app's files and reports whether
// it was for one.
func (a *App) ServeFile(w http.ResponseWriter, r *http.Request) bool {
	name, ok := strings.CutPrefix(r.URL.Path, a.base())
	if !ok {
		return false
	}
	f, ok := a.files[name]
	if !ok {
		return false
	}
	from, err := f.fsys.Open(f.name) // in the program itself: nothing is read into memory first
	if err != nil {
		return false
	}
	defer from.Close()
	h := w.Header()
	isolate(h)
	h.Set("Content-Type", f.mime)
	h.Set("Cache-Control", "public, max-age=31536000, immutable")
	size, body := f.stored, io.Reader(from)
	if f.brotli {
		h.Add("Vary", "Accept-Encoding")
		if static.Accepts(r.Header.Get("Accept-Encoding"), "br") {
			h.Set("Content-Encoding", "br")
		} else { // a browser on plain http://localhost, or a script
			size, body = f.size, brotli.NewReader(from)
		}
	}
	h.Set("Content-Length", strconv.FormatInt(size, 10))
	if r.Method != http.MethodHead {
		_, _ = io.Copy(w, body)
	}
	return true
}
