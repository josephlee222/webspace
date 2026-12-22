package site

import (
	"bytes"
	"html/template"
	"net/http"
	"sort"
	"strings"

	"github.com/josephlee222/webspace/server/internal/manifest"
)

// frontTmpl is what a browser gets for the server's bare address: the spaces
// this server hosts, each with its picture, title and ways to open it, in the
// same look as a space's own page. Plain HTML, no scripts.
var frontTmpl = template.Must(template.New("front").Parse(`<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{.Host}} · 3D Webspace</title>
<meta property="og:type" content="website">
<meta property="og:title" content="{{.Host}} · 3D Webspace">
<meta property="og:url" content="{{.URL}}">
<meta name="description" content="{{len .Spaces}} {{if eq (len .Spaces) 1}}space{{else}}spaces{{end}} on {{.Host}}">
<meta name="color-scheme" content="dark light">
<style>
body{margin:0;font:16px/1.5 system-ui,sans-serif;background:#111827;color:#f3f4f6}
main{max-width:60rem;margin:0 auto;padding:2rem 1.25rem}
header{text-align:center;margin-bottom:1.5rem}
h1{font-size:1.75rem;margin:0 0 .25rem}
p{color:#9ca3af;margin:.25rem 0}
ul{list-style:none;padding:0;margin:0;display:grid;gap:1rem;grid-template-columns:repeat(auto-fill,minmax(16rem,1fr))}
li{background:#1f2937;border-radius:16px;overflow:hidden;display:flex;flex-direction:column}
.pic{display:block;aspect-ratio:16/9;background:#374151;text-decoration:none}
.pic img{width:100%;height:100%;object-fit:cover;display:block}
.pic span{display:grid;place-items:center;height:100%;font-size:2.5rem;font-weight:700;color:#9ca3af}
.body{padding:.75rem 1rem 1rem;display:flex;flex-direction:column;gap:.25rem;flex:1}
h2{font-size:1.125rem;margin:0}
h2 a{color:inherit;text-decoration:none}
.desc{font-size:.9375rem;flex:1}
.small{font-size:.875rem}
.tag{display:inline-block;font-size:.75rem;padding:0 .5rem;border-radius:8px;background:#374151;color:#d1d5db;margin-left:.375rem;vertical-align:middle}
.ways{display:flex;flex-wrap:wrap;gap:.5rem;margin-top:.5rem}
.open{min-height:44px;line-height:44px;padding:0 1.25rem;border-radius:22px;background:#5b9cff;color:#0b1220;font-weight:600;text-decoration:none}
.also{background:#374151;color:#f3f4f6}
footer{text-align:center;margin-top:2rem}
a{color:#8ab8ff}
@media (prefers-color-scheme:light){body{background:#f9fafb;color:#111827}p{color:#4b5563}li{background:#fff;box-shadow:0 1px 3px #0002}.pic{background:#e5e7eb}.pic span{color:#6b7280}.tag{background:#e5e7eb;color:#374151}a{color:#1d4ed8}.also{background:#e5e7eb;color:#111827}}
</style>
</head><body><main>
<header><h1>{{.Host}}</h1>
<p>{{if .Spaces}}Spaces on this server.{{if not .Play}} Open one in the 3D Webspace app.{{end}}{{else}}This server has no spaces yet.{{end}}</p></header>
{{if .Spaces}}<ul>
{{range .Spaces}}<li>
<a class="pic" href="{{.Path}}">{{if .Image}}<img src="{{.Image}}" alt="" loading="lazy">{{else}}<span>{{.Initial}}</span>{{end}}</a>
<div class="body">
<h2><a href="{{.Path}}">{{.Title}}</a>{{if .Home}}<span class="tag">Home</span>{{end}}{{if .Locked}}<span class="tag">{{.Locked}}</span>{{end}}</h2>
{{if .Description}}<p class="desc">{{.Description}}</p>{{end}}
<p class="small">{{.Path}}</p>
<div class="ways">{{if .Play}}<a class="open" href="{{.Play}}">Play</a>
{{end}}<a class="open{{if .Play}} also{{end}}" href="{{.Deep}}">Open in app</a></div>
</div></li>
{{end}}</ul>
{{end}}<footer><p class="small">Don't have the app? <a href="{{.App}}">Get 3D Webspace</a> for Android or Windows.</p></footer>
</main></body></html>
`))

// frontSpace is one card on the front page.
type frontSpace struct {
	Path, Title, Description, Image, Initial, Locked string
	Play                                             string // where it runs in this browser, "" when it can't
	Deep                                             template.URL
	Home                                             bool
}

// serveFront answers a browser at "/" with the space list and reports
// whether it did. Apps (which ask for a manifest) still get the home
// redirect, and a space served at "/" keeps the bare address.
func (s *Site) serveFront(w http.ResponseWriter, r *http.Request, reg *registry) bool {
	if !reg.index || manifest.WantsManifest(r.Header.Get("Accept")) {
		return false
	}
	if _, rooted := reg.byPath["/"]; rooted {
		return false
	}
	spaces := make([]frontSpace, 0, len(reg.byPath))
	for _, sp := range reg.byPath {
		if s.listed(sp) { // a broken space would only answer 503
			f := s.frontSpace(r, sp, reg.home)
			f.Play = s.playURL(r, reg, sp.Path)
			spaces = append(spaces, f)
		}
	}
	sort.Slice(spaces, func(i, j int) bool {
		if spaces[i].Home != spaces[j].Home {
			return spaces[i].Home // the home space first
		}
		return strings.ToLower(spaces[i].Title) < strings.ToLower(spaces[j].Title)
	})
	var b bytes.Buffer
	if err := frontTmpl.Execute(&b, map[string]any{
		"Host":   r.Host,
		"URL":    requestOrigin(r) + "/",
		"App":    reg.appURL,
		"Spaces": spaces,
		"Play":   s.playURL(r, reg, "/"),
	}); err != nil {
		s.log.Warn("front page", "err", err)
		http.Error(w, "internal error", http.StatusInternalServerError)
		return true
	}
	writePage(w, b.Bytes())
	return true
}

func (s *Site) frontSpace(r *http.Request, sp *Space, home string) frontSpace {
	f := frontSpace{
		Path:  sp.Path,
		Title: strings.TrimPrefix(sp.Path, "/"),
		Deep:  deepLink(r, sp.Path),
		Home:  sp.Path == home,
	}
	switch sp.Auth {
	case "password":
		f.Locked = "Password"
	case "allowlist":
		f.Locked = "Invite only"
	}
	if m, err := sp.manifest.Get(); err == nil {
		if m.Title != "" {
			f.Title = m.Title
		}
		f.Description = m.Description
		if m.Thumbnail != "" {
			f.Image = strings.TrimSuffix(sp.Path, "/") + "/" + strings.TrimPrefix(m.Thumbnail, "./")
		}
	}
	if f.Image == "" {
		for _, c := range f.Title {
			f.Initial = strings.ToUpper(string(c))
			break
		}
	}
	return f
}
