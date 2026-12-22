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
//	GET /_play/plaza            the app for browsers, opening /plaza (web.go)
//	GET /_link/<code>           "Open in the app", for a browser's QR code (link.go)
//	GET /                       browsers: the space list ([page] index);
//	                            apps: a redirect to the home space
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
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/manifest"
	"github.com/josephlee222/webspace/server/internal/rootfs"
	"github.com/josephlee222/webspace/server/internal/static"
	"github.com/josephlee222/webspace/server/internal/webapp"
)

// WellKnownPath is the index URL from the spec.
const WellKnownPath = "/.well-known/webspace"

// Space is one served space.
type Space struct {
	config.Space
	dir      string // the space folder on disk
	files    *static.Handler
	manifest *manifest.Source
	key      string // path + folder, identifies the space across reloads
}

type registry struct {
	byPath    map[string]*Space
	ordered   []*Space          // longest path first, for prefix matching
	redirects []config.Redirect // longest path first
	banned    map[string]bool
	roles     map[string]string // key -> "owner" | "moderator"
	creators  []string          // [roles] creator
	appURL    string            // the space page's "Get the app" link
	index     bool              // browsers get the space list at "/"
	web       bool              // browsers are offered the app
	home      string            // where "/" redirects ("" or a space at "/": no redirect)
	admin     string            // [admin] token
}

// Site is the wsd HTTP handler.
type Site struct {
	log        *slog.Logger
	configFile string // "" when running without wsd.toml
	dataDir    string // used when configFile is ""

	reg      atomic.Pointer[registry]
	web      atomic.Pointer[webapp.App]
	reloadMu sync.Mutex
	stamp    string // fingerprint of what the last reload saw
	extra    Extra  // spaces wsd keeps itself (creator spaces); nil: none

	saves  sync.Map // space path -> savesEntry (Saves)
	checks sync.Map // space key -> checkEntry (Check)
	sizes  sync.Map // space key -> sizeEntry (Summary)
}

// SavesTTL is how long Saves remembers a space's answer: sessions ask on
// every join, and loading the logic files each time would be wasteful.
const SavesTTL = time.Minute

type savesEntry struct {
	at    time.Time
	saves bool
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

// Extra is a source of spaces wsd keeps itself, beside wsd.toml and the
// data_dir scan: the creator store's live revisions and drafts. A wsd.toml or
// scanned space keeps its path; an extra space that asks for a taken path is
// skipped.
type Extra interface {
	Resolved() []config.Resolved
	// Stamp changes whenever Resolved would answer differently, so Watch
	// notices without reloading every tick.
	Stamp() string
}

// ExtraReloaded is an Extra that wants to know when the site serves what
// Resolved last answered (the creator store then tells open rooms).
type ExtraReloaded interface {
	Reloaded()
}

// SetExtra adds the spaces of e and reloads. Call it before Watch.
func (s *Site) SetExtra(e Extra) error {
	s.reloadMu.Lock()
	s.extra = e
	s.reloadMu.Unlock()
	_, err := s.Reload()
	return err
}

// Taken reports whether p is a space's path, a redirect's or wsd's own,
// so the creator API never hands out an address that is in use.
func (s *Site) Taken(p string) bool {
	if config.IsReserved(p) || p == WellKnownPath || strings.HasPrefix(p, "/.well-known/") {
		return true
	}
	reg := s.reg.Load()
	if _, ok := reg.byPath[p]; ok {
		return true
	}
	for _, rd := range reg.redirects {
		if p == rd.Path || strings.HasPrefix(p, rd.Path+"/") {
			return true
		}
	}
	return false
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

// Logic loads the logic of the space served at path (space.json "logic"
// and logic/rules.json): nil without logic, and the problems when its files
// have any. Rooms call it when they open, so edits apply to the next room.
func (s *Site) Logic(path string) (*logic.Program, []string) {
	sp, ok := s.reg.Load().byPath[path]
	if !ok {
		return nil, nil
	}
	return loadLogicOf(sp)
}

// Saves reports whether the space at path keeps saved data (any saved variable
// or timer in its rules); session answers say so, so apps can suggest backing
// up the identity that owns that data.
func (s *Site) Saves(path string) bool {
	now := time.Now()
	if e, ok := s.saves.Load(path); ok && now.Sub(e.(savesEntry).at) < SavesTTL {
		return e.(savesEntry).saves
	}
	p, _ := s.Logic(path)
	v := p != nil && p.HasSaved()
	s.saves.Store(path, savesEntry{at: now, saves: v})
	return v
}

// Banned reports whether wsd.toml bans key ([realtime] banned).
func (s *Site) Banned(key string) bool { return s.reg.Load().banned[key] }

// HasConfig reports whether the site runs from a wsd.toml (so its
// sections can change on Reload).
func (s *Site) HasConfig() bool { return s.configFile != "" }

// AdminToken is wsd.toml's [admin] token as of the last reload.
func (s *Site) AdminToken() string { return s.reg.Load().admin }

// Role is key's role in wsd.toml [roles]: "owner", "moderator" or "".
func (s *Site) Role(key string) string { return s.reg.Load().roles[key] }

// Creators is wsd.toml's [roles] creator as of the last reload.
func (s *Site) Creators() []string { return s.reg.Load().creators }

// Roles lists the keys with a role, sorted, for GET /api/roles.
func (s *Site) Roles() (owners, moderators []string) {
	owners, moderators = []string{}, []string{}
	for k, r := range s.reg.Load().roles {
		if r == "owner" {
			owners = append(owners, k)
		} else {
			moderators = append(moderators, k)
		}
	}
	sort.Strings(owners)
	sort.Strings(moderators)
	return owners, moderators
}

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
	if s.extra != nil {
		taken := map[string]bool{}
		for _, r := range resolved {
			taken[r.Path] = true
		}
		for _, rd := range cfg.Redirects {
			taken[rd.Path] = true
		}
		for _, r := range s.extra.Resolved() {
			if taken[r.Path] || config.IsReserved(r.Path) {
				s.log.Warn("creator space skipped: its path is taken", "path", r.Path)
				continue
			}
			taken[r.Path] = true
			resolved = append(resolved, r)
		}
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
		s.check(sp) // logs a broken space now, not on its first visitor
	}
	for _, sp := range next.byPath {
		next.ordered = append(next.ordered, sp)
	}
	sort.Slice(next.ordered, func(i, j int) bool { return len(next.ordered[i].Path) > len(next.ordered[j].Path) })
	next.banned = map[string]bool{}
	for _, k := range cfg.Realtime.Banned {
		next.banned[k] = true
	}
	next.roles = map[string]string{}
	for _, k := range cfg.Roles.Moderator {
		next.roles[k] = "moderator"
	}
	for _, k := range cfg.Roles.Owner {
		next.roles[k] = "owner" // owner wins over moderator
	}
	next.admin = cfg.Admin.Token
	next.creators = slices.Clone(cfg.Roles.Creator)
	next.appURL = cfg.Page.AppURL
	next.index = cfg.Page.IndexOn()
	next.web = cfg.Web.On()
	if next.appURL == "" {
		next.appURL = config.DefaultAppURL
	}
	if _, rooted := next.byPath["/"]; !rooted {
		next.home = cfg.Home
	}
	if next.home != old.home && next.home != "" {
		changed = true
		s.log.Info("home", "to", next.home)
	}
	next.redirects = sortedRedirects(cfg.Redirects)
	if !slices.Equal(next.redirects, old.redirects) {
		changed = true
		for _, rd := range next.redirects {
			s.log.Info("redirect", "path", rd.Path, "to", rd.To)
		}
	}
	s.reg.Store(next)
	for _, sp := range oldByKey {
		changed = true
		s.checks.Delete(sp.key)
		s.log.Info("space removed", "path", sp.Path)
		// Requests that already opened a file finish; new ones get 404.
	}
	s.stamp = s.fingerprint(cfg)
	if er, ok := s.extra.(ExtraReloaded); ok {
		er.Reloaded()
	}
	return changed, nil
}

// privateWriter keeps a response out of shared caches whatever the handler
// sets: "private, no-store" is written last, just before the header goes.
type privateWriter struct {
	http.ResponseWriter
	sent bool
}

func (p *privateWriter) WriteHeader(code int) {
	if !p.sent {
		p.sent = true
		p.Header().Set("Cache-Control", "private, no-store")
	}
	p.ResponseWriter.WriteHeader(code)
}

func (p *privateWriter) Write(b []byte) (int, error) {
	if !p.sent {
		p.WriteHeader(http.StatusOK)
	}
	return p.ResponseWriter.Write(b)
}

// Unwrap lets http.ResponseController reach the connection.
func (p *privateWriter) Unwrap() http.ResponseWriter { return p.ResponseWriter }

// sortedRedirects copies redirects, longest path first.
func sortedRedirects(in []config.Redirect) []config.Redirect {
	out := append([]config.Redirect(nil), in...)
	sort.SliceStable(out, func(i, j int) bool { return len(out[i].Path) > len(out[j].Path) })
	return out
}

func openSpace(r config.Resolved, key string) (*Space, error) {
	root := rootfs.Dir(r.Root)
	if err := root.Check(); err != nil {
		return nil, err
	}
	return &Space{
		Space:    r.Space,
		dir:      r.Root,
		files:    static.FromFS(root).Hide(logic.RulesDir), // rules and answers stay on the server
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
	if s.extra != nil {
		b.WriteString(s.extra.Stamp())
		b.WriteByte('|')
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
	if p == webapp.Path || strings.HasPrefix(p, webapp.Path+"/") {
		s.serveWeb(w, r, reg)
		return
	}
	if strings.HasPrefix(p, LinkPath) {
		s.serveLink(w, r, reg)
		return
	}
	if p == "/" && s.serveFront(w, r, reg) {
		return
	}
	if p == "/" && reg.home != "" {
		// The bare address (https://host, webspace://host) opens the home
		// space in the app. Apps follow redirects like browsers, and every
		// app version does, so the address bar then shows the space's own
		// address.
		w.Header().Set("Cache-Control", "no-cache")
		w.Header().Add("Vary", "Accept")
		to := reg.home
		if r.URL.RawQuery != "" {
			to += "?" + r.URL.RawQuery
		}
		http.Redirect(w, r, to, http.StatusTemporaryRedirect)
		return
	}
	for _, rd := range reg.redirects {
		if p == rd.Path || strings.HasPrefix(p, rd.Path+"/") {
			// The rest of the path follows, so /gallery/space.json and
			// /gallery/scene.glb land on the same files over there.
			redirect(w, r, rd.To+strings.TrimPrefix(p, rd.Path))
			return
		}
	}
	for _, sp := range reg.ordered {
		base := strings.TrimSuffix(sp.Path, "/") // "" for the root space
		if p != sp.Path && !strings.HasPrefix(p, base+"/") {
			continue
		}
		if sp.Gate != nil {
			// A creator draft: its editors' apps send their creator token.
			// Nothing of it may sit in a shared cache.
			w = &privateWriter{ResponseWriter: w}
			if !sp.Gate(r) {
				http.Error(w, "only this space's editors can open its draft", http.StatusForbidden)
				return
			}
		}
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
		if !s.listed(sp) {
			continue // broken: apps would only get a 503
		}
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

// pageCSS is the look of a page about one thing: the space's page and a
// browser's code (link.go).
const pageCSS = `
body{margin:0;min-height:100vh;display:grid;place-items:center;font:16px/1.5 system-ui,sans-serif;background:#111827;color:#f3f4f6}
main{max-width:34rem;padding:1.5rem;text-align:center}
img{width:100%;aspect-ratio:16/9;object-fit:cover;border-radius:16px;background:#1f2937}
h1{font-size:1.75rem;margin:1rem 0 .25rem}
p{color:#9ca3af;margin:.25rem 0 1rem}
.open{display:inline-block;min-height:48px;line-height:48px;padding:0 1.75rem;border-radius:24px;background:#5b9cff;color:#0b1220;font-weight:600;text-decoration:none}
.also{background:#374151;color:#f3f4f6}
.ways{display:flex;flex-wrap:wrap;gap:.75rem;justify-content:center;margin:0 0 1rem}
.small{font-size:.875rem}
a{color:#8ab8ff}
@media (prefers-color-scheme:light){body{background:#f9fafb;color:#111827}p{color:#4b5563}a{color:#1d4ed8}img,.also{background:#e5e7eb}.also{color:#111827}}
`

// pageTmpl is what a browser gets for a space's address, which is the link
// people share: "Play in this browser", which runs the app right there, "Open in
// the app" with the webspace:// link, the space's picture and description, a
// link to the app, and Open Graph tags so chat apps show a preview card. No
// scripts.
var pageTmpl = template.Must(template.New("page").Parse(`<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{.Title}} · 3D Webspace</title>
<link rel="webspace" href="{{.Manifest}}">
<meta property="og:type" content="website">
<meta property="og:title" content="{{.Title}}">
<meta property="og:url" content="{{.URL}}">
{{if .Description}}<meta name="description" content="{{.Description}}">
<meta property="og:description" content="{{.Description}}">
{{end}}{{if .Image}}<meta property="og:image" content="{{.Image}}">
<meta name="twitter:card" content="summary_large_image">
{{end}}<meta name="color-scheme" content="dark light">
<style>` + pageCSS + `</style>
</head><body><main>
{{if .Image}}<img src="{{.Image}}" alt="">
{{end}}<h1>{{.Title}}</h1>
{{if .Description}}<p>{{.Description}}</p>
{{end}}<p class="small">{{.Host}}</p>
<div class="ways">{{if .Play}}<a class="open" href="{{.Play}}">Play in this browser</a>
<a class="open also" href="{{.Deep}}">Open in the app</a>{{else}}<a class="open" href="{{.Deep}}">Open in 3D Webspace</a>{{end}}</div>
<p class="small">{{if .Play}}The app runs faster and remembers you on every server.{{else}}Don't have the app?{{end}} <a href="{{.App}}">Get 3D Webspace</a> for Android or Windows{{if not .Play}}, then open this page again{{end}}.</p>
</main></body></html>
`))

// servePage answers browsers: the landing page above. Its
// <link rel="webspace"> also lets the client find the manifest without
// content negotiation.
func (s *Site) servePage(w http.ResponseWriter, r *http.Request, sp *Space) {
	reg := s.reg.Load()
	data := map[string]any{
		"Title":    sp.Path,
		"Manifest": strings.TrimSuffix(sp.Path, "/") + "/" + config.ManifestName,
		"Deep":     deepLink(r, sp.Path),
		"Host":     r.Host,
		"URL":      requestOrigin(r) + sp.Path,
		"App":      reg.appURL,
	}
	if m, err := sp.manifest.Get(); err == nil {
		if m.Title != "" {
			data["Title"] = m.Title
		}
		data["Description"] = m.Description
		if m.Thumbnail != "" {
			data["Image"] = requestOrigin(r) + strings.TrimSuffix(sp.Path, "/") + "/" + strings.TrimPrefix(m.Thumbnail, "./")
		}
	}
	if sp.Gate == nil { // a draft opens only with its editors' app
		data["Play"] = s.playURL(r, reg, sp.Path)
	}
	var b bytes.Buffer
	_ = pageTmpl.Execute(&b, data)
	writePage(w, b.Bytes())
}

// writePage sends one of wsd's own HTML pages: no scripts, pictures only
// from this server, and Vary: Accept since the same address gives apps a
// manifest or a redirect.
func writePage(w http.ResponseWriter, body []byte) {
	h := w.Header()
	h.Set("Content-Type", "text/html; charset=utf-8")
	h.Set("Cache-Control", "no-cache")
	h.Add("Vary", "Accept")
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Content-Security-Policy", "default-src 'none'; img-src 'self'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'")
	_, _ = w.Write(body)
}

// requestOrigin is the scheme and host the browser used, for absolute
// links in the page (Open Graph needs them). Behind a TLS-terminating proxy
// it follows X-Forwarded-Proto; the value only shapes links in this page.
func requestOrigin(r *http.Request) string {
	scheme := "http"
	if r.TLS != nil || strings.EqualFold(r.Header.Get("X-Forwarded-Proto"), "https") {
		scheme = "https"
	}
	return scheme + "://" + r.Host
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

// acceptsGzip reports whether an Accept-Encoding header allows gzip.
var acceptsGzip = static.AcceptsGzip
