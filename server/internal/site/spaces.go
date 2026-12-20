package site

import (
	"encoding/json"
	"net/http"
	"sort"
	"strings"
)

// SpacesPath lists the spaces for apps (0.4.0 R.10).
const SpacesPath = "/api/spaces"

// SpaceEntry is one space in GET /api/spaces.
type SpaceEntry struct {
	Path        string `json:"path"`
	Title       string `json:"title"`
	Description string `json:"description,omitempty"`
	Thumbnail   string `json:"thumbnail,omitempty"` // a path on this server
	Players     int    `json:"players"`
	MinApp      string `json:"min_app,omitempty"`
	Auth        string `json:"auth"` // open | password | allowlist
	Home        bool   `json:"home,omitempty"`
}

// SpacesAnswer is the body of GET /api/spaces.
type SpacesAnswer struct {
	Spaces []SpaceEntry `json:"spaces"`
}

// SpacesHandler answers GET /api/spaces: the listed spaces (not hidden,
// not broken), home first and then by title, with how many people are in
// each now (players(path); nil counts none).
func (s *Site) SpacesHandler(players func(path string) int) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		reg := s.reg.Load()
		out := SpacesAnswer{Spaces: []SpaceEntry{}}
		for _, sp := range reg.byPath {
			if !s.listed(sp) {
				continue
			}
			e := SpaceEntry{Path: sp.Path, Title: strings.TrimPrefix(sp.Path, "/"), Auth: sp.Auth,
				Home: sp.Path == reg.home, MinApp: s.check(sp).MinApp}
			if e.Auth == "" {
				e.Auth = "open"
			}
			if m, err := sp.manifest.Get(); err == nil {
				if m.Title != "" {
					e.Title = m.Title
				}
				e.Description = m.Description
				if m.Thumbnail != "" {
					e.Thumbnail = strings.TrimSuffix(sp.Path, "/") + "/" + strings.TrimPrefix(m.Thumbnail, "./")
				}
			}
			if players != nil {
				e.Players = players(sp.Path)
			}
			out.Spaces = append(out.Spaces, e)
		}
		sort.Slice(out.Spaces, func(i, j int) bool {
			a, b := out.Spaces[i], out.Spaces[j]
			if a.Home != b.Home {
				return a.Home
			}
			return strings.ToLower(a.Title) < strings.ToLower(b.Title)
		})
		h := w.Header()
		h.Set("Content-Type", "application/json")
		h.Set("Cache-Control", "no-cache")
		h.Set("Access-Control-Allow-Origin", "*")
		_ = json.NewEncoder(w).Encode(out)
	})
}
