package config

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/testspace"
)

func writeConfig(t *testing.T, body string) string {
	t.Helper()
	dir := t.TempDir()
	p := filepath.Join(dir, "wsd.toml")
	if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestLoadAndResolve(t *testing.T) {
	file := writeConfig(t, `
listen = ":9000"
data_dir = "data"

[[space]]
path = "/museum/"
dir = "halls"
auth = "password"
password = "hunter2"
`)
	data := filepath.Join(filepath.Dir(file), "data")
	testspace.Space(t, data, "halls", "Halls")
	testspace.Space(t, data, "plaza", "Plaza")
	testspace.Write(t, data, map[string]string{"empty/readme.txt": "x", ".hidden/space.json": "{}"})

	c, err := Load(file)
	if err != nil {
		t.Fatal(err)
	}
	if c.Listen != ":9000" || c.DataDir != data {
		t.Errorf("config %+v", c)
	}
	got, err := c.Resolve()
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 2 {
		t.Fatalf("resolved %+v", got)
	}
	if got[0].Path != "/museum" || got[0].Auth != "password" || got[0].MaxUsers != DefaultMaxUsers || got[0].Root != filepath.Join(data, "halls") {
		t.Errorf("explicit space %+v", got[0])
	}
	if got[1].Path != "/plaza" || got[1].Auth != "open" {
		t.Errorf("scanned space %+v", got[1])
	}
}

func TestDefaultScansDataDir(t *testing.T) {
	data := t.TempDir()
	testspace.Space(t, data, "plaza", "Plaza")
	got, err := Default(data).Resolve()
	if err != nil || len(got) != 1 || got[0].Path != "/plaza" {
		t.Fatalf("%+v %v", got, err)
	}
	if Default(data).Listen != DefaultListen {
		t.Error("default listen")
	}
}

func TestConfigErrors(t *testing.T) {
	cases := map[string]string{
		`bogus = 1`: "unknown keys",
		`[[space]]
path = "museum"
dir = "m"`: "must start with /",
		`[[space]]
path = "/a/../b"
dir = "m"`: "dot segment",
		`[[space]]
path = "/a"
dir = "../m"`: "outside data_dir",
		`[[space]]
path = "/a"
dir = "m"
auth = "magic"`: "auth",
		`[[space]]
path = "/a"
dir = "m"
[[space]]
path = "/a/"
dir = "n"`: "used twice",
		`listen = [`: "config",
		`[[redirect]]
path = "/"
to = "https://x.example/"`: "whole site",
		`[[redirect]]
path = "/g"
to = "/elsewhere"`: "absolute http",
		`[[redirect]]
path = "/g"
to = "webspace://x.example/g"`: "absolute http",
		`[[space]]
path = "/g"
dir = "g"
[[redirect]]
path = "/g"
to = "https://x.example/g"`: "used twice",
		`home = "/"`:      "send the site to itself",
		`home = "plaza"`:  "must start with /",
		`home = "/admin"`: "reserved",
		`[realtime]
banned = ["x"]`: "realtime.banned",
		`[roles]
moderator = ["x"]`: "roles.moderator",
		`[roles]
owner = ["x"]`: "roles.owner",
		`[realtime]
max_conns_per_ip = -1`: "max_conns_per_ip",
		`[[space]]
path = "/api"
dir = "a"`: "reserved",
		`[[redirect]]
path = "/rt/x"
to = "https://x.example/"`: "reserved",
		`[[space]]
path = "/p"
dir = "p"
auth = "password"`: "needs a password",
		`[[space]]
path = "/p"
dir = "p"
auth = "allowlist"
allow = ["not-a-key"]`: "not a base64url",
		`[[space]]
path = "/admin"
dir = "a"`: "reserved",
		`[admin]
token = "short"`: "admin.token",
		`[tls]
acme = true`: "needs at least one",
		`[tls]
acme = true
domains = ["a.example"]
cert_file = "c.pem"
key_file = "k.pem"`: "not both",
		`[tls]
cert_file = "c.pem"`: "go together",
		`[tls]
acme = true
domains = ["https://a.example/"]`: "not a host name",
		`[tls]
acme = true
domains = ["a.example"]
directory_url = "http://insecure.example/dir"`: "want an https URL",
	}
	for body, want := range cases {
		_, err := Load(writeConfig(t, body))
		if err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("%q: err %v, want %q", body, err, want)
		}
	}
}

func TestMissingDataDir(t *testing.T) {
	if _, err := Default(filepath.Join(t.TempDir(), "nope")).Resolve(); err == nil {
		t.Fatal("expected an error")
	}
}

func TestCleanPath(t *testing.T) {
	for in, want := range map[string]string{"/": "/", "/a": "/a", "/a/b/": "/a/b"} {
		if got, err := CleanPath(in); err != nil || got != want {
			t.Errorf("%q -> %q, %v", in, got, err)
		}
	}
	for _, bad := range []string{"", "a", "//a", "/a//b", "/.git", "/a/./b"} {
		if _, err := CleanPath(bad); err == nil {
			t.Errorf("%q accepted", bad)
		}
	}
}

func TestRedirectWinsOverScannedFolder(t *testing.T) {
	file := writeConfig(t, `
data_dir = "data"
[[redirect]]
path = "/gallery/"
to = "http://127.0.0.1:8081/gallery/"
`)
	data := filepath.Join(filepath.Dir(file), "data")
	testspace.Space(t, data, "gallery", "Gallery")
	testspace.Space(t, data, "plaza", "Plaza")
	c, err := Load(file)
	if err != nil {
		t.Fatal(err)
	}
	if r := c.Redirects[0]; r.Path != "/gallery" || r.To != "http://127.0.0.1:8081/gallery" {
		t.Errorf("redirect not cleaned: %+v", r)
	}
	got, err := c.Resolve()
	if err != nil || len(got) != 1 || got[0].Path != "/plaza" {
		t.Fatalf("%+v %v", got, err)
	}
}

func TestAllowlistAcceptsKeysAndScanSkipsReserved(t *testing.T) {
	file := writeConfig(t, `
data_dir = "data"
[[space]]
path = "/vip"
dir = "vip"
auth = "allowlist"
allow = ["11qYAYKxCrfVS_7TyWQHOg7hcvPapiMlrwIaaPcHURo"]
`)
	data := filepath.Join(filepath.Dir(file), "data")
	testspace.Space(t, data, "vip", "VIP")
	testspace.Space(t, data, "api", "Not served")
	c, err := Load(file)
	if err != nil {
		t.Fatal(err)
	}
	rs, err := c.Resolve()
	if err != nil {
		t.Fatal(err)
	}
	if len(rs) != 1 || rs[0].Path != "/vip" || len(rs[0].Allow) != 1 {
		t.Fatalf("resolved %+v", rs)
	}
}

func TestTLSDefaults(t *testing.T) {
	file := writeConfig(t, `
data_dir = "."
[tls]
acme = true
domains = ["spaces.example.com"]
`)
	c, err := Load(file)
	if err != nil {
		t.Fatal(err)
	}
	if !c.TLS.Enabled() || c.Listen != DefaultTLSListen || c.TLS.HTTPListen != DefaultHTTPListen {
		t.Fatalf("tls defaults: listen %q http %q", c.Listen, c.TLS.HTTPListen)
	}
	if want := filepath.Join(filepath.Dir(file), DefaultCertCache); c.TLS.CacheDir != want {
		t.Fatalf("cache_dir %q, want %q", c.TLS.CacheDir, want)
	}

	// Without [tls], plain HTTP on the old default port.
	c, err = Load(writeConfig(t, `data_dir = "."`))
	if err != nil {
		t.Fatal(err)
	}
	if c.TLS.Enabled() || c.Listen != DefaultListen || c.TLS.HTTPListen != "" {
		t.Fatalf("plain defaults: %+v listen %q", c.TLS, c.Listen)
	}
}

func TestCrashDefaults(t *testing.T) {
	file := writeConfig(t, "[crash]\nenabled = true\n")
	testspace.Space(t, filepath.Join(filepath.Dir(file), "spaces"), "plaza", "Plaza")
	c, err := Load(file)
	if err != nil {
		t.Fatal(err)
	}
	want := Crash{Enabled: true, Dir: filepath.Join(filepath.Dir(file), DefaultCrashDir), MaxReports: DefaultCrashMax, PerHour: DefaultCrashRate}
	if c.Crash != want {
		t.Errorf("crash %+v, want %+v", c.Crash, want)
	}
}

func TestAvatarsDefaults(t *testing.T) {
	file := writeConfig(t, "[avatars]\nenabled = true\n")
	c, err := Load(file)
	if err != nil {
		t.Fatal(err)
	}
	want := Avatars{Enabled: true, Dir: filepath.Join(filepath.Dir(file), DefaultAvatarDir), QuotaMB: DefaultAvatarMB, PerHour: DefaultAvatarRate}
	if c.Avatars != want {
		t.Errorf("avatars %+v, want %+v", c.Avatars, want)
	}
	if c, _ = Load(writeConfig(t, `data_dir = "."`)); c.Avatars.Enabled {
		t.Error("avatars are off unless enabled")
	}
}

func TestStoreDefaults(t *testing.T) {
	file := writeConfig(t, `data_dir = "spaces"`)
	c, err := Load(file)
	if err != nil {
		t.Fatal(err)
	}
	want := Store{Path: filepath.Join(filepath.Dir(file), "spaces", DefaultStoreFile), MaxMB: DefaultStoreMB,
		BackupEveryHours: DefaultBackupHours, BackupKeep: DefaultBackupKeep}
	if c.Store != want {
		t.Errorf("store %+v, want %+v", c.Store, want)
	}
	c, err = Load(writeConfig(t, "[store]\npath = \"saved/logic.db\"\nmax_mb = 4\nbackup_dir = \"backups\"\n"))
	if err != nil {
		t.Fatal(err)
	}
	if !filepath.IsAbs(c.Store.Path) || !strings.HasSuffix(c.Store.Path, filepath.Join("saved", "logic.db")) || c.Store.MaxMB != 4 ||
		!filepath.IsAbs(c.Store.BackupDir) {
		t.Errorf("store %+v", c.Store)
	}
	if d := Default("spaces"); d.Store.Path != filepath.Join("spaces", DefaultStoreFile) {
		t.Errorf("default store %+v", d.Store)
	}
}

func TestCreatorDefaults(t *testing.T) {
	file := writeConfig(t, "[creator]\nenabled = true\n[roles]\ncreator = [\"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\"]\n")
	c, err := Load(file)
	if err != nil {
		t.Fatal(err)
	}
	want := Creator{Enabled: true, Dir: filepath.Join(filepath.Dir(file), DefaultCreatorDir), Prefix: "/",
		SpacesPerCreator: DefaultCreatorMax, SourceMB: DefaultCreatorMB, RevisionsKept: DefaultCreatorRevs,
		BuildsPerHour: DefaultCreatorRate}
	if c.Creator != want || len(c.Roles.Creator) != 1 {
		t.Errorf("creator %+v, want %+v", c.Creator, want)
	}
	if c, _ = Load(writeConfig(t, "[creator]\nprefix = \"/make/\"\n")); c.Creator.Enabled || c.Creator.Prefix != "/make" {
		t.Errorf("creator %+v", c.Creator)
	}
	for body, msg := range map[string]string{
		"[creator]\nprefix = \"make\"\n":                              "creator.prefix",
		"[creator]\nprefix = \"/admin\"\n":                            "reserved",
		"[roles]\ncreator = [\"nope\"]\n":                             "roles.creator",
		"[[space]]\npath = \"/x\"\ndir = \"x\"\nauth = \"editors\"\n": "creator drafts only",
	} {
		if _, err := Load(writeConfig(t, body)); err == nil || !strings.Contains(err.Error(), msg) {
			t.Errorf("%q: %v, want %q", body, err, msg)
		}
	}
}
