// Package site routes HTTP requests to the spaces wsd serves and reloads the
// space list while running.
//
// Routes, for a space at /plaza:
//
//	GET /.well-known/webspace   index of every space (path -> manifest)
//	GET /plaza, /plaza/         Accept: application/webspace+json -> manifest,
//	                            anything else -> an HTML page that links it
//	GET /plaza/space.json       the filled manifest
//	GET /plaza/<file>           static files from the space folder
//
// Reload is cheap and safe to call at any time: requests in flight keep the
// registry they started with.
package site

import (
	"bytes"
	"compress/gzip"
	"context"
	"fmt"
	"html/template"
	"log/slog"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/manifest"
	"github.com/josephlee222/webspace/server/internal/rootfs"
	"github.com/josephlee222/webspace/server/internal/static"
)

// WellKnownPath is the index URL from the spec.
const WellKnownPath = "/.well-known/webspace"

// Space is one served space.
type Space struct {
	config.Space
	files    *static.Handler
	manifest *manifest.Source
	key      string // path + folder, identifies the space across reloads
}

type registry struct {
	byPath    map[string]*Space
	ordered   []*Space          // longest path first, for prefix matching
	redirects []config.Redirect // longest path first
	banned    map[string]bool
}

// Site is the wsd HTTP handler.
type Site struct {
	log        *slog.Logger
	configFile string // "" when running without wsd.toml
	dataDir    string // used when configFile is ""

	reg      atomic.Pointer[registry]
	reloadMu sync.Mutex
	stamp    string // fingerprint of what the last reload saw
}

// New creates a site from a wsd.toml file, or, when configFile is "", from
// the sub-folders of dataDir. It loads the space list once.
func New(log *slog.Logger, configFile, dataDir string) (*Site, error) {
	s := &Site{log: log, configFile: configFile, dataDir: dataDir}
	s.reg.Store(&registry{byPath: map[string]*Space{}})
	if _, err := s.Reload(); err != nil {
		return nil, err
	}
	return s, nil
}

func (s *Site) loadConfig() (*config.Config, error) {
	if s.configFile == "" {
		return config.Default(s.dataDir), nil
	}
	return config.Load(s.configFile)
}

// Spaces lists the served spaces, sorted by path.
func (s *Site) Spaces() []config.Space {
	r := s.reg.Load()
	out := make([]config.Space, 0, len(r.byPath))
	for _, sp := range r.byPath {
		out = append(out, sp.Space)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Path < out[j].Path })
	return out
}

// Lookup returns the space served at path (exactly, as in wsd.toml) and its
// filled manifest. The manifest is nil when it cannot be built right now.
func (s *Site) Lookup(path string) (config.Space, *manifest.Manifest, bool) {
	sp, ok := s.reg.Load().byPath[path]
	if !ok {
		return config.Space{}, nil, false
	}
	m, err := sp.manifest.Get()
	if err != nil {
		return sp.Space, nil, true
	}
	return sp.Space, m, true
}

// Banned reports whether wsd.toml bans key ([realtime] banned).
func (s *Site) Banned(key string) bool { return s.reg.Load().banned[key] }

// Reload rereads the configuration and rescans data_dir. Spaces that did not
// change keep their open folder and manifest cache. It reports whether the
// space list changed.
func (s *Site) Reload() (bool, error) {
	s.reloadMu.Lock()
	defer s.reloadMu.Unlock()

	cfg, err := s.loadConfig()
	if err != nil {
		return false, err
	}
	resolved, err := cfg.Resolve()
	if err != nil {
		return false, err
	}
	old := s.reg.Load()
	oldByKey := map[string]*Space{}
	for _, sp := range old.byPath {
		oldByKey[sp.key] = sp
	}
	next := &registry{byPath: map[string]*Space{}}
	changed := len(resolved) != len(old.byPath)
	for _, r := range resolved {
		abs, _ := filepath.Abs(r.Root)
		key := r.Path + "\x00" + abs
		if sp, ok := oldByKey[key]; ok {
			// Same folder and path: keep the manifest cache.
			// Copy, because requests may be reading the old registry.
			cp := *sp
			cp.Space = r.Space
			next.byPath[r.Path] = &cp
			delete(oldByKey, key)
			continue
		}
		changed = true
		sp, err := openSpace(r, key)
		if err != nil {
			s.log.Warn("space skipped", "path", r.Path, "dir", r.Root, "err", err)
			continue
		}
		next.byPath[r.Path] = sp
		s.log.Info("space added", "path", r.Path, "dir", r.Root)
	}
	for _, sp := range next.byPath {
		next.ordered = append(next.ordered, sp)
	}
	sort.Slice(next.ordered, func(i, j int) bool { return len(next.ordered[i].Path) > len(next.ordered[j].Path) })
	next.banned = map[string]bool{}
	for _, k := range cfg.Realtime.Banned {
		next.banned[k] = true
	}
	next.redirects = append([]config.Redirect(nil), cfg.Redirects...)
	sort.Slice(next.redirects, func(i, j int) bool { return len(next.redirects[i].Path) > len(next.redirects[j].Path) })
	if !slices.Equal(next.redirects, old.redirects) {
		changed = true
		for _, rd := range next.redirects {
			s.log.Info("redirect", "path", rd.Path, "to", rd.To)
		}
	}
	s.reg.Store(next)
	for _, sp := range oldByKey {
		changed = true
		s.log.Info("space removed", "path", sp.Path)
		// Requests that already opened a file finish; new ones get 404.
	}
	s.stamp = s.fingerprint(cfg)
	return changed, nil
}

func openSpace(r config.Resolved, key string) (*Space, error) {
	root := rootfs.Dir(r.Root)
	if err := root.Check(); err != nil {
		return nil, err
	}
	return &Space{
		Space:    r.Space,
		files:    static.FromFS(root),
		manifest: manifest.NewSource(root),
		key:      key,
	}, nil
}

// fingerprint summarises what Reload depends on: the config file and which
// sub-folders of data_dir hold a space.json. Manifest edits inside a space
// do not count: manifest.Source notices those on the next request.
func (s *Site) fingerprint(cfg *config.Config) string {
	var b strings.Builder
	if s.configFile != "" {
		if fi, err := os.Stat(s.configFile); err == nil {
			fmt.Fprintf(&b, "%d %d|", fi.Size(), fi.ModTime().UnixNano())
		}
	}
	ents, _ := os.ReadDir(cfg.DataDir)
	for _, e := range ents {
		if !e.IsDir() {
			continue
		}
		if _, err := os.Stat(filepath.Join(cfg.DataDir, e.Name(), config.ManifestName)); err == nil {
			b.WriteString(e.Name())
			b.WriteByte('|')
		}
	}
	return b.String()
}

// Watch polls every interval and reloads when the config file or the set of
// space folders changed. Polling (not OS file events) behaves the same on
// Windows, Linux and macOS, and on network and container volumes.
func (s *Site) Watch(ctx context.Context, interval time.Duration) {
	t := time.NewTicker(interval)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			cfg, err := s.loadConfig()
			if err != nil {
				s.log.Warn("config not reloaded", "err", err)
				continue
			}
			s.reloadMu.Lock()
			same := s.fingerprint(cfg) == s.stamp
			s.reloadMu.Unlock()
			if same {
				continue
			}
			if _, err := s.Reload(); err != nil {
				s.log.Warn("reload failed", "err", err)
			}
		}
	}
}

// Close removes every space; later requests get 404.
func (s *Site) Close() {
	s.reg.Store(&registry{byPath: map[string]*Space{}})
}

// ServeHTTP implements http.Handler.
func (s *Site) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.Header().Set("Allow", "GET, HEAD")
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	reg := s.reg.Load()
	p := r.URL.Path
	if p == WellKnownPath {
		s.serveIndex(w, r, reg)
		return
	}
	for _, rd := range reg.redirects {
		if p == rd.Path || strings.HasPrefix(p, rd.Path+"/") {
			// The rest of the path follows, so /gallery/space.json and
			// /gallery/scene.glb land on the same files over there.
			w.Header().Set("Cache-Control", "no-cache")
			http.Redirect(w, r, rd.To+strings.TrimPrefix(p, rd.Path), http.StatusTemporaryRedirect)
			return
		}
	}
	for _, sp := range reg.ordered {
		base := strings.TrimSuffix(sp.Path, "/") // "" for the root space
		switch {
		case p == sp.Path || p == base+"/":
			if manifest.WantsManifest(r.Header.Get("Accept")) {
				s.serveManifest(w, r, sp)
			} else {
				s.servePage(w, r, sp)
			}
			return
		case p == base+"/"+config.ManifestName:
			s.serveManifest(w, r, sp)
			return
		case strings.HasPrefix(p, base+"/"):
			r2 := r.Clone(r.Context())
			r2.URL.Path = strings.TrimPrefix(p, base)
			sp.files.ServeHTTP(w, r2)
			return
		}
	}
	http.NotFound(w, r)
}

func (s *Site) serveManifest(w http.ResponseWriter, r *http.Request, sp *Space) {
	m, err := sp.manifest.Get()
	if err != nil {
		s.log.Warn("manifest unavailable", "path", sp.Path, "err", err)
		http.Error(w, "space manifest unavailable", http.StatusServiceUnavailable)
		return
	}
	h := w.Header()
	h.Set("Content-Type", manifest.MediaType)
	// The manifest's relative URLs resolve against its own URL. When it is
	// served at the space path (/plaza), Content-Location names that URL
	// (/plaza/space.json), so "scene.glb" means /plaza/scene.glb.
	h.Set("Content-Location", strings.TrimSuffix(sp.Path, "/")+"/"+config.ManifestName)
	h.Set("Cache-Control", "no-cache") // revalidate: cheap with the ETag
	h.Set("ETag", m.ETag)
	h.Add("Vary", "Accept")
	writeJSON(w, r, m.Body, m.ETag)
}

func (s *Site) serveIndex(w http.ResponseWriter, r *http.Request, reg *registry) {
	var entries []manifest.Entry
	for _, sp := range reg.byPath {
		e := manifest.Entry{Path: sp.Path, Manifest: strings.TrimSuffix(sp.Path, "/") + "/" + config.ManifestName}
		if m, err := sp.manifest.Get(); err == nil {
			e.Title = m.Title
		}
		entries = append(entries, e)
	}
	sort.Slice(entries, func(i, j int) bool { return entries[i].Path < entries[j].Path })
	body, err := manifest.MarshalIndex(entries)
	if err != nil {
		http.Error(w, "internal error", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-cache")
	writeJSON(w, r, body, "")
}

var pageTmpl = template.Must(template.New("page").Parse(`<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{.Title}}</title>
<link rel="webspace" href="{{.Manifest}}">
</head><body>
<h1>{{.Title}}</h1>
<p>This is a 3D space. Open it in 3D Webspace: <a href="{{.Deep}}">{{.Deep}}</a></p>
</body></html>
`))

// servePage answers browsers: a page whose <link rel="webspace"> lets the
// client find the manifest even without content negotiation.
func (s *Site) servePage(w http.ResponseWriter, r *http.Request, sp *Space) {
	title := sp.Path
	if m, err := sp.manifest.Get(); err == nil && m.Title != "" {
		title = m.Title
	}
	var b bytes.Buffer
	_ = pageTmpl.Execute(&b, map[string]string{
		"Title":    title,
		"Manifest": strings.TrimSuffix(sp.Path, "/") + "/" + config.ManifestName,
		"Deep":     "webspace://" + r.Host + sp.Path,
	})
	h := w.Header()
	h.Set("Content-Type", "text/html; charset=utf-8")
	h.Set("Cache-Control", "no-cache")
	h.Add("Vary", "Accept")
	h.Set("X-Content-Type-Options", "nosniff")
	_, _ = w.Write(b.Bytes())
}

// writeJSON sends body with a conditional GET check and gzip when the client
// accepts it and the body is big enough to gain from it.
func writeJSON(w http.ResponseWriter, r *http.Request, body []byte, etag string) {
	if etag != "" && strings.Contains(r.Header.Get("If-None-Match"), etag) {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	if len(body) >= 1024 && acceptsGzip(r.Header.Get("Accept-Encoding")) {
		var z bytes.Buffer
		zw, _ := gzip.NewWriterLevel(&z, gzip.BestCompression)
		_, _ = zw.Write(body)
		_ = zw.Close()
		h.Set("Content-Encoding", "gzip")
		h.Add("Vary", "Accept-Encoding")
		body = z.Bytes()
	}
	h.Set("Content-Length", fmt.Sprint(len(body)))
	if r.Method == http.MethodHead {
		return
	}
	_, _ = w.Write(body)
}

func acceptsGzip(ae string) bool {
	for _, part := range strings.Split(ae, ",") {
		f := strings.Fields(strings.ReplaceAll(part, ";", " "))
		if len(f) == 0 || !strings.EqualFold(f[0], "gzip") {
			continue
		}
		for _, p := range f[1:] {
			if v, ok := strings.CutPrefix(p, "q="); ok {
				q, err := strconv.ParseFloat(v, 64)
				return err == nil && q > 0
			}
		}
		return true
	}
	return false
}
