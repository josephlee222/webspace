package site

import (
	"fmt"
	"slices"
	"sort"

	"github.com/josephlee222/webspace/server/internal/audit"
)

// Preview says what Reload would change, without changing anything, for the
// admin page's Reload config confirm. Each line is one change in words: "Adds
// /yard (folder yard)", "Removes /city", "/farm: max users 64 → 32", "Gives
// moderator to 7f3a…c19e". Settings that need a restart are not listed: Reload
// does not apply them either.
func (s *Site) Preview() ([]string, error) {
	s.reloadMu.Lock()
	defer s.reloadMu.Unlock()
	cfg, err := s.loadConfig()
	if err != nil {
		return nil, err
	}
	resolved, err := cfg.Resolve()
	if err != nil {
		return nil, err
	}
	old := s.reg.Load()
	out := []string{}
	seen := map[string]bool{}
	for _, r := range resolved {
		seen[r.Path] = true
		sp, ok := old.byPath[r.Path]
		if !ok {
			out = append(out, fmt.Sprintf("Adds %s (folder %s)", r.Path, r.Root))
			continue
		}
		if sp.dir != r.Root {
			out = append(out, fmt.Sprintf("%s: folder %s → %s", r.Path, sp.dir, r.Root))
		}
		if a, b := authName(sp.Auth), authName(r.Auth); a != b {
			out = append(out, fmt.Sprintf("%s: access %s → %s", r.Path, a, b))
		} else if sp.Password != r.Password {
			out = append(out, r.Path+": new password")
		} else if !slices.Equal(sp.Allow, r.Allow) {
			out = append(out, fmt.Sprintf("%s: allow list %d → %d keys", r.Path, len(sp.Allow), len(r.Allow)))
		}
		if sp.MaxUsers != r.MaxUsers {
			out = append(out, fmt.Sprintf("%s: max users %d → %d", r.Path, sp.MaxUsers, r.MaxUsers))
		}
		if sp.Hidden != r.Hidden {
			out = append(out, fmt.Sprintf("%s: %s", r.Path, map[bool]string{true: "hidden from the lists", false: "listed again"}[r.Hidden]))
		}
	}
	for path := range old.byPath {
		if !seen[path] {
			out = append(out, "Removes "+path)
		}
	}
	roles := map[string]string{}
	for _, k := range cfg.Roles.Moderator {
		roles[k] = "moderator"
	}
	for _, k := range cfg.Roles.Owner {
		roles[k] = "owner"
	}
	var keys []string
	for k := range roles {
		keys = append(keys, k)
	}
	for k := range old.roles {
		if _, ok := roles[k]; !ok {
			keys = append(keys, k)
		}
	}
	sort.Strings(keys)
	for _, k := range keys {
		switch a, b := old.roles[k], roles[k]; {
		case a == b:
		case b == "":
			out = append(out, fmt.Sprintf("Takes %s from %s", a, audit.Short(k)))
		default:
			out = append(out, fmt.Sprintf("Gives %s to %s", b, audit.Short(k)))
		}
	}
	if n := len(cfg.Realtime.Banned); n != len(old.banned) {
		out = append(out, fmt.Sprintf("wsd.toml bans %d → %d", len(old.banned), n))
	}
	home := cfg.Home
	if _, rooted := old.byPath["/"]; rooted {
		home = ""
	}
	if home != old.home {
		out = append(out, fmt.Sprintf("Home %q → %q", old.home, home))
	}
	if !slices.Equal(sortedRedirects(cfg.Redirects), old.redirects) {
		out = append(out, "Redirects change")
	}
	if cfg.Admin.Token != old.admin {
		out = append(out, "Admin token changes: everyone signed in here is signed out")
	}
	if cfg.Page.IndexOn() != old.index {
		out = append(out, map[bool]string{true: "Front page space list on", false: "Front page space list off"}[cfg.Page.IndexOn()])
	}
	if cfg.Web.On() != old.web {
		out = append(out, map[bool]string{true: "Play in the browser on", false: "Play in the browser off"}[cfg.Web.On()])
	}
	return out, nil
}

func authName(a string) string {
	if a == "" {
		return "open"
	}
	return a
}
