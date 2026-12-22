package site

import (
	"html/template"
	"net/http"
	"net/url"
	"path"
	"strings"

	"github.com/josephlee222/webspace/server/internal/webapp"
)

// The app for browsers (internal/webapp): "Play in this browser" on a space's
// page leads to /_play and the space's own path, where the app runs and opens
// that space.

// SetWebApp gives the site the browser app this wsd carries (nil: none).
// [web] enabled = false in wsd.toml keeps it from being offered.
func (s *Site) SetWebApp(a *webapp.App) { s.web.Store(a) }

// playURL is where the app opens a space in a browser, or "" when
// that can't be offered to this one.
func (s *Site) playURL(r *http.Request, reg *registry, space string) string {
	if !reg.web || s.web.Load() == nil || !secure(r) {
		return ""
	}
	return webapp.Path + escaped(space)
}

func escaped(p string) string { return (&url.URL{Path: p}).EscapedPath() }

// secure reports whether the browser sees this page as secure, which the app
// needs for its threads: over https, or on the same machine. Browsers send
// Sec-Fetch-Mode only then, so a proxy that hides the https still counts.
func secure(r *http.Request) bool {
	if r.Header.Get("Sec-Fetch-Mode") != "" || strings.HasPrefix(requestOrigin(r), "https:") {
		return true
	}
	host := strings.ToLower((&url.URL{Host: r.Host}).Hostname())
	return host == "localhost" || strings.HasSuffix(host, ".localhost") || host == "127.0.0.1" || host == "::1"
}

// serveWeb answers everything under /_play.
func (s *Site) serveWeb(w http.ResponseWriter, r *http.Request, reg *registry) {
	app := s.web.Load()
	if app != nil && reg.web && app.ServeFile(w, r) {
		return
	}
	at := path.Clean("/" + strings.TrimPrefix(r.URL.Path, webapp.Path))
	sp := reg.byPath[at]
	if sp == nil || app == nil || !reg.web {
		// Without the app, or for a space that is on another server by now
		// ([[redirect]]), the space's own page knows what to say.
		w.Header().Set("Cache-Control", "no-cache")
		http.Redirect(w, r, escaped(at), http.StatusTemporaryRedirect)
		return
	}
	if sp.Gate != nil && !sp.Gate(r) {
		http.Error(w, "only this space's editors can open its draft", http.StatusForbidden)
		return
	}
	d := describe(sp)
	app.ServePage(w, webapp.Space{Path: escaped(sp.Path), Title: d.Title, Image: d.Thumbnail,
		Deep: deepLink(r, sp.Path), AppURL: reg.appURL})
}

// deepLink opens the space at p in the installed app.
func deepLink(r *http.Request, p string) template.URL {
	return template.URL("webspace://" + r.Host + escaped(p)) //nolint:gosec // the scheme is ours
}

// movedHeader names the address a browser's script would be redirected to.
const movedHeader = "Webspace-Location"

// redirect sends the request to another address. A script in a browser (the
// app at /_play) can't follow a redirect to another server, nor see where it
// led, so it is told in a header instead, and takes the tab there.
func redirect(w http.ResponseWriter, r *http.Request, to string) {
	h := w.Header()
	h.Set("Cache-Control", "no-cache")
	if r.Header.Get("Sec-Fetch-Mode") == "cors" {
		h.Set(movedHeader, to)
		h.Add("Vary", "Sec-Fetch-Mode")
		w.WriteHeader(http.StatusNoContent)
		return
	}
	http.Redirect(w, r, to, http.StatusTemporaryRedirect)
}
