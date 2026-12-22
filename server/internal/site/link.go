package site

import (
	"bytes"
	"html/template"
	"net/http"
	"regexp"
)

// LinkPath is where the QR code of a browser's "Who is visiting?" card leads:
// a phone's camera opens it, and its button hands the code to the app
// (webspace://host/_link/<code>), which asks before it answers
// (internal/handover carries the answer).
const LinkPath = "/_link/"

// A code is the handover's id and the browser's public key, in base64url.
var linkCode = regexp.MustCompile(`^[A-Za-z0-9_-]{20,100}$`)

var linkTmpl = template.Must(template.New("link").Parse(`<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Be the same person in your browser · 3D Webspace</title>
<meta name="robots" content="noindex">
<meta name="referrer" content="no-referrer">
<meta name="color-scheme" content="dark light">
<style>` + pageCSS + `</style>
</head><body><main>
<h1>Be the same person in your browser</h1>
<p>Open this in the app. It asks first, then lets the browser with this code be you on {{.Host}}, with your coins and roles.</p>
<div class="ways"><a class="open" href="{{.Deep}}">Open in the app</a></div>
<p class="small">Only do this for a code on a screen in front of you. It works once, for two minutes.</p>
<p class="small">Don't have the app? Pick a name in the browser instead, or <a href="{{.App}}">get 3D Webspace</a> for Android or Windows.</p>
</main></body></html>
`))

func (s *Site) serveLink(w http.ResponseWriter, r *http.Request, reg *registry) {
	code := r.URL.Path[len(LinkPath):]
	if !linkCode.MatchString(code) {
		http.NotFound(w, r)
		return
	}
	var b bytes.Buffer
	_ = linkTmpl.Execute(&b, map[string]any{"Host": r.Host, "Deep": deepLink(r, LinkPath+code), "App": reg.appURL})
	writePage(w, b.Bytes())
}
