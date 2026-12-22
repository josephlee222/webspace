// Package config loads wsd.toml and finds the spaces to serve.
//
// Spaces come from two places: [[space]] entries in wsd.toml, and every
// sub-folder of data_dir that holds a space.json (served at /<folder>).
// An explicit entry wins over the folder scan for the same folder.
//
//	listen = ":8080"
//	data_dir = "./spaces"
//	home = "/plaza"      # the bare address (https://host/) leads to this space
//
//	[[space]]
//	path = "/museum"
//	dir = "museum"
//	auth = "open"        # open | password | allowlist
//	password = "..."     # auth = "password": asked once per key
//	allow = ["<key>"]    # auth = "allowlist": base64url Ed25519 public keys
//	max_users = 64       # more users open another instance of the room
//
//	[realtime]
//	max_conns_per_ip = 8 # open sockets per client address
//	trust_proxy = false  # client address from X-Forwarded-For (behind a proxy)
//	banned = ["<key>"]   # keys refused everywhere
//
//	[roles]              # reloaded with the file (docs/hosting.md, Roles)
//	owner = ["<key>"]    # can mute and remove moderators and everyone else
//	moderator = ["<key>"]  # can mute and remove people without a role
//	creator = ["<key>"]  # can make and publish spaces ([creator]; invites add more)
//
//	[creator]            # people make and publish spaces from the app (docs/hosting.md)
//	enabled = true       # the creator API at /api/create; off by default
//	dir = "creator"      # sources, drafts and revisions; next to wsd.toml
//	prefix = "/"         # creator spaces live under this path
//	spaces_per_creator = 5
//	source_mb = 32       # the source of one space (voxspace.json, .vox, panes, sounds)
//	revisions_kept = 10  # published revisions kept per space (the live one always)
//	builds_per_hour = 20 # draft builds per creator
//
//	[reports]            # people can report someone from the person card
//	enabled = true       # POST /api/report; the admin page lists them
//	per_hour = 5         # per reporter
//	file = "reports.jsonl"   # keep them across restarts (default: memory only)
//
//	[[redirect]]         # this path now lives on another server
//	path = "/gallery"
//	to = "https://other.example/gallery"
//
//	[admin]
//	token = "..."        # at least 16 characters; without it /admin works only from localhost
//
//	[crash]              # accept opt-in crash reports at POST /api/crash
//	enabled = true
//	dir = "crash"        # one JSON file per report
//	max_reports = 1000   # oldest deleted past this
//	per_hour = 10        # per client address
//
//	[avatars]            # share imported avatars with people in the same room
//	enabled = true       # PUT/GET /api/avatars/<sha256>
//	dir = "avatars"      # one .glb per avatar, named by its SHA-256
//	quota_mb = 512       # least recently used avatars deleted past this
//	per_hour = 20        # uploads per person and per client address
//
//	[store]              # saved variables of space logic (docs/logic.md, Saved data)
//	path = "logic.db"    # default data_dir/logic.db; created when a space first saves
//	max_mb = 16          # saved data of one space
//	backup_dir = "backups"   # a copy of the store every backup_every_hours (24); "" = none
//	backup_keep = 14     # newest copies kept
//
//	[tls]                # serve HTTPS directly (see docs/hosting.md)
//	acme = true          # get and renew certificates from Let's Encrypt
//	domains = ["spaces.example.com"]
//	email = "you@example.com"   # optional, for expiry notices
//	cache_dir = "certs"  # certificates and the ACME account key
//	http_listen = ":80"  # ACME HTTP-01 challenges and redirects to HTTPS
//	cert_file = "..."    # or: a certificate you manage yourself
//	key_file = "..."
package config

import (
	"encoding/base64"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"

	"github.com/BurntSushi/toml"
)

// ManifestName is the file that marks a folder as a space.
const ManifestName = "space.json"

// Config is the parsed wsd.toml.
type Config struct {
	Listen    string     `toml:"listen"`
	DataDir   string     `toml:"data_dir"`
	Home      string     `toml:"home"` // where "/" redirects, unless a space is served at "/"
	TLS       TLS        `toml:"tls"`
	Spaces    []Space    `toml:"space"`
	Redirects []Redirect `toml:"redirect"`
	Realtime  Realtime   `toml:"realtime"`
	Roles     Roles      `toml:"roles"`
	Reports   Reports    `toml:"reports"`
	Admin     Admin      `toml:"admin"`
	Crash     Crash      `toml:"crash"`
	Avatars   Avatars    `toml:"avatars"`
	Store     Store      `toml:"store"`
	Page      Page       `toml:"page"`
	Web       Web        `toml:"web"`
	Creator   Creator    `toml:"creator"`
}

// Creator turns on the creator API (docs/hosting.md "Letting people make
// spaces"): people the host names make, test and publish voxel spaces from the
// app. Off by default; read at start-up.
type Creator struct {
	Enabled          bool   `toml:"enabled"`
	Dir              string `toml:"dir"`    // default "creator", next to wsd.toml
	Prefix           string `toml:"prefix"` // default "/": creator spaces live under it
	SpacesPerCreator int    `toml:"spaces_per_creator"`
	SourceMB         int    `toml:"source_mb"`
	RevisionsKept    int    `toml:"revisions_kept"`
	BuildsPerHour    int    `toml:"builds_per_hour"`
}

// Page configures the HTML page browsers get for a space's address, the page a
// shared link opens. Reloaded with the file.
type Page struct {
	// AppURL is where the page's "Get the app" link goes; default
	// DefaultAppURL. Point it at your own builds if you ship them.
	AppURL string `toml:"app_url"`
	// Index turns the space list browsers get at "/" on or off (default on). A
	// space served at "/" always wins over it.
	Index *bool `toml:"index"`
}

// IndexOn reports whether browsers get the space list at "/".
func (p Page) IndexOn() bool { return p.Index == nil || *p.Index }

// Web is the app for browsers that wsd carries: "Play in this browser" on a
// space's page. Reloaded with the file.
type Web struct {
	Enabled *bool `toml:"enabled"` // default true
}

// On reports whether browsers are offered the app.
func (w Web) On() bool { return w.Enabled == nil || *w.Enabled }

// DefaultAppURL is the 3D Webspace release page.
const DefaultAppURL = "https://github.com/josephlee222/webspace/releases/latest"

// Crash lets apps that opted in send crash reports to POST /api/crash. Off by
// default; read at start-up.
type Crash struct {
	Enabled    bool   `toml:"enabled"`
	Dir        string `toml:"dir"`         // default "crash", next to wsd.toml
	MaxReports int    `toml:"max_reports"` // oldest are deleted past this; default 1000
	PerHour    int    `toml:"per_hour"`    // reports per client address per hour; default 10
}

// Avatars lets people in a room share the avatars they imported: the app
// uploads its avatar file to /api/avatars/<sha256> with its room session
// token, and the others fetch it from there. Off by default; read at start-up.
type Avatars struct {
	Enabled bool   `toml:"enabled"`
	Dir     string `toml:"dir"`      // default "avatars", next to wsd.toml
	QuotaMB int    `toml:"quota_mb"` // disk use; least recently used past it are deleted; default 512
	PerHour int    `toml:"per_hour"` // uploads per key and per client address per hour; default 20
}

// Store is where wsd keeps the saved data of space logic: one bbolt file,
// opened the first time a space with saved variables opens a room. Read at
// start-up.
type Store struct {
	Path  string `toml:"path"`   // default "logic.db" in data_dir; relative paths are next to wsd.toml
	MaxMB int    `toml:"max_mb"` // saved data of one space; default 16
	// BackupDir gets a copy of the store every BackupEveryHours (default
	// 24); the newest BackupKeep (default 14) stay. "" = no backups.
	BackupDir        string  `toml:"backup_dir"`
	BackupEveryHours float64 `toml:"backup_every_hours"`
	BackupKeep       int     `toml:"backup_keep"`
}

// Admin configures the /admin page. It is read at start-up.
type Admin struct {
	// Token lets remote browsers in. Without it, only requests from the
	// same machine (loopback, no proxy headers) reach /admin.
	Token string `toml:"token"`
}

// MinAdminToken is the shortest token accepted.
const MinAdminToken = 16

// Realtime holds the multiplayer limits. MaxConnsPerIP and TrustProxy are
// read at start-up; Banned is reloaded with the rest of the file.
type Realtime struct {
	MaxConnsPerIP int      `toml:"max_conns_per_ip"`
	TrustProxy    bool     `toml:"trust_proxy"`
	Banned        []string `toml:"banned"`
}

// Roles names the keys with a role on this server. Reloaded with the rest of
// the file. A key in both lists is an owner.
type Roles struct {
	Owner     []string `toml:"owner"`
	Moderator []string `toml:"moderator"`
	// Creator keys may make and publish spaces when [creator] is on;
	// invites made on the admin page add more (kept in [creator] dir).
	Creator []string `toml:"creator"`
}

// Reports lets people report someone from the app's person card (POST
// /api/report, room token). On by default; read at start-up.
type Reports struct {
	Enabled *bool  `toml:"enabled"` // default true
	PerHour int    `toml:"per_hour"`
	File    string `toml:"file"` // JSON lines; "" keeps reports in memory
}

// On reports whether reports are accepted.
func (r Reports) On() bool { return r.Enabled == nil || *r.Enabled }

// DefaultReportsPerHour is [reports] per_hour when unset.
const DefaultReportsPerHour = 5

// Redirect sends a path, and everything under it, to another address with
// 307 Temporary Redirect. Clients follow it like any link, so a portal on
// this server can lead to a space that moved, or lives, elsewhere.
type Redirect struct {
	Path string `toml:"path"` // URL path, "/gallery"; not "/"
	To   string `toml:"to"`   // absolute http(s) URL
}

// TLS makes wsd serve HTTPS itself, with certificates from an ACME CA
// (Let's Encrypt by default) or from files. Read at start-up. Without it wsd
// serves plain HTTP, for a reverse proxy or a LAN.
type TLS struct {
	ACME         bool     `toml:"acme"`
	Domains      []string `toml:"domains"`
	Email        string   `toml:"email"`
	CacheDir     string   `toml:"cache_dir"`     // default "certs", next to wsd.toml
	DirectoryURL string   `toml:"directory_url"` // ACME directory; default Let's Encrypt
	HTTPListen   string   `toml:"http_listen"`   // default ":80"; "off" to disable
	CertFile     string   `toml:"cert_file"`
	KeyFile      string   `toml:"key_file"`
}

// Enabled reports whether wsd serves HTTPS itself.
func (t TLS) Enabled() bool { return t.ACME || t.CertFile != "" }

// Space is one served space.
type Space struct {
	Path     string   `toml:"path"` // URL path, "/museum"; "/" serves the space at the site root
	Dir      string   `toml:"dir"`  // folder inside data_dir
	Auth     string   `toml:"auth"` // open | password | allowlist
	Password string   `toml:"password"`
	Allow    []string `toml:"allow"` // base64url (no padding) Ed25519 public keys
	MaxUsers int      `toml:"max_users"`
	// Hidden leaves the space off the front page and the space lists
	// (/.well-known/webspace, /api/spaces); its link still works.
	Hidden bool `toml:"hidden"`

	// Set by wsd for spaces it adds itself (creator drafts), never by
	// wsd.toml: Editors decides who may join a space whose Auth is
	// AuthEditors, and Gate who may download its files.
	Editors func(key string) bool      `toml:"-"`
	Gate    func(r *http.Request) bool `toml:"-"`
}

// AuthEditors is the access mode of a creator space's draft: only the
// keys Editors accepts may join. wsd.toml cannot set it.
const AuthEditors = "editors"

// Reserved paths belong to wsd itself (session API, realtime socket, admin
// page, health check, the app for browsers, codes that hand it a key), so no
// space, redirect or scanned folder can use them.
var Reserved = []string{"/api", "/rt", "/admin", "/healthz", "/_play", "/_link"}

// IsReserved reports whether p is, or is under, a reserved path.
func IsReserved(p string) bool {
	for _, r := range Reserved {
		if p == r || strings.HasPrefix(p, r+"/") {
			return true
		}
	}
	return false
}

// ValidKey reports whether k is a base64url (no padding) Ed25519 public key.
func ValidKey(k string) bool {
	b, err := base64.RawURLEncoding.DecodeString(k)
	return err == nil && len(b) == 32
}

// Defaults for anything wsd.toml leaves out.
const (
	DefaultListen      = ":8080"
	DefaultDataDir     = "./spaces"
	DefaultAuth        = "open"
	DefaultMaxUsers    = 64
	DefaultMaxConns    = 32 // a class or an office on one Wi-Fi address fills a quiz room
	DefaultTLSListen   = ":443"
	DefaultHTTPListen  = ":80"
	DefaultCertCache   = "certs"
	DefaultCrashDir    = "crash"
	DefaultCrashMax    = 1000
	DefaultCrashRate   = 10
	DefaultAvatarDir   = "avatars"
	DefaultAvatarMB    = 512
	DefaultAvatarRate  = 20
	DefaultStoreFile   = "logic.db"
	DefaultStoreMB     = 16
	DefaultBackupHours = 24
	DefaultBackupKeep  = 14
	DefaultCreatorDir  = "creator"
	DefaultCreatorMax  = 5
	DefaultCreatorMB   = 32
	DefaultCreatorRevs = 10
	DefaultCreatorRate = 20
)

// Load reads a wsd.toml file. Relative data_dir values resolve against the
// file's folder, so a config works from any working directory.
func Load(file string) (*Config, error) {
	var c Config
	md, err := toml.DecodeFile(file, &c)
	if err != nil {
		return nil, fmt.Errorf("config %s: %w", file, err)
	}
	if un := md.Undecoded(); len(un) > 0 {
		keys := make([]string, len(un))
		for i, k := range un {
			keys[i] = k.String()
		}
		return nil, fmt.Errorf("config %s: unknown keys: %s", file, strings.Join(keys, ", "))
	}
	if c.DataDir != "" && !filepath.IsAbs(c.DataDir) {
		c.DataDir = filepath.Join(filepath.Dir(file), c.DataDir)
	}
	if c.TLS.ACME && c.TLS.CacheDir == "" {
		c.TLS.CacheDir = DefaultCertCache
	}
	if c.Crash.Enabled && c.Crash.Dir == "" {
		c.Crash.Dir = DefaultCrashDir
	}
	if c.Avatars.Enabled && c.Avatars.Dir == "" {
		c.Avatars.Dir = DefaultAvatarDir
	}
	if c.Creator.Enabled && c.Creator.Dir == "" {
		c.Creator.Dir = DefaultCreatorDir
	}
	for _, p := range []*string{&c.TLS.CacheDir, &c.TLS.CertFile, &c.TLS.KeyFile, &c.Crash.Dir, &c.Avatars.Dir, &c.Store.Path,
		&c.Store.BackupDir, &c.Reports.File, &c.Creator.Dir} {
		if *p != "" && !filepath.IsAbs(*p) {
			*p = filepath.Join(filepath.Dir(file), *p)
		}
	}
	c.applyDefaults()
	return &c, c.check()
}

// Default is the configuration used when there is no wsd.toml.
func Default(dataDir string) *Config {
	c := &Config{DataDir: dataDir}
	c.applyDefaults()
	return c
}

func (c *Config) applyDefaults() {
	if c.Listen == "" {
		c.Listen = DefaultListen
		if c.TLS.Enabled() {
			c.Listen = DefaultTLSListen
		}
	}
	if c.TLS.Enabled() && c.TLS.HTTPListen == "" {
		c.TLS.HTTPListen = DefaultHTTPListen
	}
	if c.DataDir == "" {
		c.DataDir = DefaultDataDir
	}
	if c.Realtime.MaxConnsPerIP == 0 {
		c.Realtime.MaxConnsPerIP = DefaultMaxConns
	}
	if c.Crash.MaxReports <= 0 {
		c.Crash.MaxReports = DefaultCrashMax
	}
	if c.Crash.PerHour <= 0 {
		c.Crash.PerHour = DefaultCrashRate
	}
	if c.Avatars.QuotaMB <= 0 {
		c.Avatars.QuotaMB = DefaultAvatarMB
	}
	if c.Avatars.PerHour <= 0 {
		c.Avatars.PerHour = DefaultAvatarRate
	}
	if c.Reports.PerHour <= 0 {
		c.Reports.PerHour = DefaultReportsPerHour
	}
	if c.Store.Path == "" {
		c.Store.Path = filepath.Join(c.DataDir, DefaultStoreFile)
	}
	if c.Store.MaxMB <= 0 {
		c.Store.MaxMB = DefaultStoreMB
	}
	if c.Store.BackupEveryHours <= 0 {
		c.Store.BackupEveryHours = DefaultBackupHours
	}
	if c.Store.BackupKeep <= 0 {
		c.Store.BackupKeep = DefaultBackupKeep
	}
	cr := &c.Creator
	if cr.Prefix == "" {
		cr.Prefix = "/"
	}
	if cr.SpacesPerCreator <= 0 {
		cr.SpacesPerCreator = DefaultCreatorMax
	}
	if cr.SourceMB <= 0 {
		cr.SourceMB = DefaultCreatorMB
	}
	if cr.RevisionsKept <= 0 {
		cr.RevisionsKept = DefaultCreatorRevs
	}
	if cr.BuildsPerHour <= 0 {
		cr.BuildsPerHour = DefaultCreatorRate
	}
	for i := range c.Spaces {
		s := &c.Spaces[i]
		if s.Auth == "" {
			s.Auth = DefaultAuth
		}
		if s.MaxUsers == 0 {
			s.MaxUsers = DefaultMaxUsers
		}
	}
}

func (c *Config) check() error {
	var errs []error
	seen := map[string]bool{}
	for i, s := range c.Spaces {
		where := fmt.Sprintf("space[%d]", i)
		p, err := CleanPath(s.Path)
		if err != nil {
			errs = append(errs, fmt.Errorf("%s.path: %w", where, err))
		} else if seen[p] {
			errs = append(errs, fmt.Errorf("%s.path %q is used twice", where, p))
		} else if IsReserved(p) {
			errs = append(errs, fmt.Errorf("%s.path %q is reserved for wsd", where, p))
		}
		seen[p] = true
		c.Spaces[i].Path = p
		if _, err := cleanDir(s.Dir); err != nil {
			errs = append(errs, fmt.Errorf("%s.dir: %w", where, err))
		}
		switch s.Auth {
		case "open":
		case AuthEditors:
			errs = append(errs, fmt.Errorf("%s.auth %q is for creator drafts only", where, s.Auth))
		case "password":
			if s.Password == "" {
				errs = append(errs, fmt.Errorf("%s: auth \"password\" needs a password", where))
			}
		case "allowlist":
			for _, k := range s.Allow {
				if !ValidKey(k) {
					errs = append(errs, fmt.Errorf("%s.allow: %q is not a base64url Ed25519 public key", where, k))
				}
			}
		default:
			errs = append(errs, fmt.Errorf("%s.auth %q: want open, password or allowlist", where, s.Auth))
		}
		if s.MaxUsers < 1 {
			errs = append(errs, fmt.Errorf("%s.max_users must be at least 1", where))
		}
	}
	if c.Realtime.MaxConnsPerIP < 1 {
		errs = append(errs, errors.New("realtime.max_conns_per_ip must be at least 1"))
	}
	for _, k := range c.Realtime.Banned {
		if !ValidKey(k) {
			errs = append(errs, fmt.Errorf("realtime.banned: %q is not a base64url Ed25519 public key", k))
		}
	}
	for name, keys := range map[string][]string{"roles.owner": c.Roles.Owner, "roles.moderator": c.Roles.Moderator,
		"roles.creator": c.Roles.Creator} {
		for _, k := range keys {
			if !ValidKey(k) {
				errs = append(errs, fmt.Errorf("%s: %q is not a base64url Ed25519 public key", name, k))
			}
		}
	}
	if p, err := CleanPath(c.Creator.Prefix); err != nil {
		errs = append(errs, fmt.Errorf("creator.prefix: %w", err))
	} else if IsReserved(p) {
		errs = append(errs, fmt.Errorf("creator.prefix %q is reserved for wsd", p))
	} else {
		c.Creator.Prefix = p
	}
	if t := c.Admin.Token; t != "" && len(t) < MinAdminToken {
		errs = append(errs, fmt.Errorf("admin.token must be at least %d characters", MinAdminToken))
	}
	errs = append(errs, c.TLS.check()...)
	if c.Home != "" {
		p, err := CleanPath(c.Home)
		switch {
		case err != nil:
			errs = append(errs, fmt.Errorf("home: %w", err))
		case p == "/":
			errs = append(errs, errors.New(`home: "/" would send the site to itself`))
		case IsReserved(p):
			errs = append(errs, fmt.Errorf("home %q is reserved for wsd", p))
		default:
			c.Home = p
		}
	}
	for i, r := range c.Redirects {
		where := fmt.Sprintf("redirect[%d]", i)
		p, err := CleanPath(r.Path)
		switch {
		case err != nil:
			errs = append(errs, fmt.Errorf("%s.path: %w", where, err))
		case p == "/":
			errs = append(errs, fmt.Errorf("%s.path: \"/\" would redirect the whole site", where))
		case seen[p]:
			errs = append(errs, fmt.Errorf("%s.path %q is used twice", where, p))
		case IsReserved(p):
			errs = append(errs, fmt.Errorf("%s.path %q is reserved for wsd", where, p))
		}
		seen[p] = true
		c.Redirects[i].Path = p
		u, err := url.Parse(r.To)
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
			errs = append(errs, fmt.Errorf("%s.to %q: want an absolute http or https URL", where, r.To))
		} else {
			c.Redirects[i].To = strings.TrimSuffix(r.To, "/")
		}
	}
	return errors.Join(errs...)
}

func (t TLS) check() []error {
	var errs []error
	files := t.CertFile != "" || t.KeyFile != ""
	switch {
	case t.ACME && files:
		errs = append(errs, errors.New("tls: use acme or cert_file/key_file, not both"))
	case t.ACME && len(t.Domains) == 0:
		errs = append(errs, errors.New("tls.acme needs at least one entry in tls.domains"))
	case files && (t.CertFile == "" || t.KeyFile == ""):
		errs = append(errs, errors.New("tls: cert_file and key_file go together"))
	}
	for _, d := range t.Domains {
		if d == "" || strings.ContainsAny(d, "/:* ") || strings.HasPrefix(d, ".") || strings.HasSuffix(d, ".") {
			errs = append(errs, fmt.Errorf("tls.domains: %q is not a host name", d))
		}
	}
	if t.DirectoryURL != "" {
		if u, err := url.Parse(t.DirectoryURL); err != nil || u.Scheme != "https" || u.Host == "" {
			errs = append(errs, fmt.Errorf("tls.directory_url %q: want an https URL", t.DirectoryURL))
		}
	}
	return errs
}

// CleanPath checks a URL path for a space: it starts with "/", has no
// trailing slash (except "/" itself), no empty, "." or ".." segments and no
// segment starting with a dot.
func CleanPath(p string) (string, error) {
	if !strings.HasPrefix(p, "/") {
		return "", fmt.Errorf("%q must start with /", p)
	}
	if p == "/" {
		return p, nil
	}
	p = strings.TrimSuffix(p, "/")
	for _, seg := range strings.Split(p[1:], "/") {
		if seg == "" || strings.HasPrefix(seg, ".") {
			return "", fmt.Errorf("%q has an empty or dot segment", p)
		}
	}
	return p, nil
}

func cleanDir(d string) (string, error) {
	if d == "" {
		return "", errors.New("is empty")
	}
	d = filepath.ToSlash(d)
	if path.IsAbs(d) || filepath.IsAbs(d) {
		return "", fmt.Errorf("%q must be relative to data_dir", d)
	}
	c := path.Clean(d)
	if c == ".." || strings.HasPrefix(c, "../") {
		return "", fmt.Errorf("%q points outside data_dir", d)
	}
	return c, nil
}

// Resolved is a space with its folder as an OS path.
type Resolved struct {
	Space
	Root string // absolute or data_dir-relative OS path of the space folder
}

// Resolve lists the spaces to serve: the explicit entries, then one per
// sub-folder of data_dir that holds a space.json and has no entry. Sorted by
// path. Folders whose name is not a valid path segment are skipped.
func (c *Config) Resolve() ([]Resolved, error) {
	var out []Resolved
	claimed := map[string]bool{}
	for _, s := range c.Spaces {
		d, _ := cleanDir(s.Dir)
		claimed[d] = true
		out = append(out, Resolved{Space: s, Root: filepath.Join(c.DataDir, filepath.FromSlash(d))})
	}
	ents, err := os.ReadDir(c.DataDir)
	if err != nil {
		return nil, fmt.Errorf("data_dir %s: %w", c.DataDir, err)
	}
	taken := map[string]bool{}
	for _, r := range out {
		taken[r.Path] = true
	}
	for _, r := range c.Redirects {
		taken[r.Path] = true // a redirect wins over a scanned folder
	}
	for _, e := range ents {
		name := e.Name()
		if !e.IsDir() || strings.HasPrefix(name, ".") || claimed[name] {
			continue
		}
		root := filepath.Join(c.DataDir, name)
		if st, err := os.Stat(filepath.Join(root, ManifestName)); err != nil || !st.Mode().IsRegular() {
			continue
		}
		p, err := CleanPath("/" + name)
		if err != nil || taken[p] || IsReserved(p) {
			continue
		}
		out = append(out, Resolved{
			Space: Space{Path: p, Dir: name, Auth: DefaultAuth, MaxUsers: DefaultMaxUsers},
			Root:  root,
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Path < out[j].Path })
	return out, nil
}
