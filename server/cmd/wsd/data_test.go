package main

import (
	"bytes"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/admin"
	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/store"
)

const dataExport = `{"format":"webspace-saved/1","space":"/farm","room":{"season":"spring"},
 "players":{"abc123":{"name":"Ann","seen":1700000000,"vars":{"coins":50}},
            "def456":{"name":"Bob","seen":1700000100,"vars":{"coins":7}}}}`

func wsdData(t *testing.T, want int, args ...string) string {
	t.Helper()
	var out, errb bytes.Buffer
	if code := run(append([]string{"data"}, args...), &out, &errb); code != want {
		t.Fatalf("wsd data %v: exit %d, want %d\n%s%s", args, code, want, out.String(), errb.String())
	}
	return out.String() + errb.String()
}

func TestDataCommand(t *testing.T) {
	dir := t.TempDir()
	db := filepath.Join(dir, "logic.db")
	in := filepath.Join(dir, "in.json")
	if err := os.WriteFile(in, []byte(dataExport), 0o644); err != nil {
		t.Fatal(err)
	}
	if out := wsdData(t, 0, "--store", db, "list"); !strings.Contains(out, "nothing saved yet") {
		t.Fatalf("list of no file: %s", out)
	}
	if _, err := os.Stat(db); err == nil {
		t.Fatal("list made the store file")
	}
	if out := wsdData(t, 0, "--store", db, "import", "/farm", in); !strings.Contains(out, "imported 2 players") {
		t.Fatalf("import: %s", out)
	}
	if out := wsdData(t, 0, "--store", db, "list"); !strings.Contains(out, "/farm") || !strings.Contains(out, " 2 ") {
		t.Fatalf("list: %s", out)
	}
	if out := wsdData(t, 0, "--store", db, "players", "/farm", "bo"); !strings.Contains(out, "def456") || strings.Contains(out, "abc123") {
		t.Fatalf("players: %s", out)
	}
	if out := wsdData(t, 0, "--store", db, "show", "/farm", "abc123"); !strings.Contains(out, "coins = 50") {
		t.Fatalf("show player: %s", out)
	}
	if out := wsdData(t, 0, "--store", db, "show", "/farm"); !strings.Contains(out, `season = "spring"`) {
		t.Fatalf("show room: %s", out)
	}
	exp := filepath.Join(dir, "farm.json")
	wsdData(t, 0, "--store", db, "export", "/farm", exp)
	if b, _ := os.ReadFile(exp); !strings.Contains(string(b), `"Bob"`) {
		t.Fatalf("export file: %s", b)
	}
	wsdData(t, 2, "--store", db, "reset", "/farm", "--player", "abc123") // no --yes
	wsdData(t, 0, "--store", db, "reset", "/farm", "--player", "abc123", "--yes")
	if out := wsdData(t, 0, "--store", db, "players", "/farm"); strings.Contains(out, "abc123") {
		t.Fatalf("player after reset: %s", out)
	}
	bk := filepath.Join(dir, "copy.db")
	wsdData(t, 0, "--store", db, "backup", bk)
	st, err := store.Open(bk, true)
	if err != nil {
		t.Fatal(err)
	}
	st.Close()
	wsdData(t, 0, "--store", db, "reset", "/farm", "--yes")
	if out := wsdData(t, 0, "--store", db, "list"); !strings.Contains(out, "nothing saved yet") {
		t.Fatalf("list after space reset: %s", out)
	}
	wsdData(t, 2, "--store", db, "show")
	wsdData(t, 2, "--store", db, "nope")
}

// While a wsd holds the store, export and backup come from its admin page
// on this machine; other commands say what to do.
func TestDataCommandWhileServing(t *testing.T) {
	dir := t.TempDir()
	db := filepath.Join(dir, "logic.db")
	st, err := store.Open(db, false)
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	d := saved.NewData(st)
	if _, err := d.Import("/farm", strings.NewReader(dataExport), false); err != nil {
		t.Fatal(err)
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	admin.New(admin.Config{Saved: d}).Register(mux)
	srv := &http.Server{Handler: mux}
	go srv.Serve(ln)
	defer srv.Close()

	cfg := filepath.Join(dir, "wsd.toml")
	toml := "listen = \"" + ln.Addr().String() + "\"\ndata_dir = \".\"\n[store]\npath = \"logic.db\"\n"
	if err := os.WriteFile(cfg, []byte(toml), 0o644); err != nil {
		t.Fatal(err)
	}
	if out := wsdData(t, 1, "--config", cfg, "list"); !strings.Contains(out, "in use by a running wsd") {
		t.Fatalf("list while serving: %s", out)
	}
	if out := wsdData(t, 0, "--config", cfg, "export", "/farm"); !strings.Contains(out, `"Ann"`) {
		t.Fatalf("export while serving: %s", out)
	}
	bk := filepath.Join(dir, "copy.db")
	if out := wsdData(t, 0, "--config", cfg, "backup", bk); !strings.Contains(out, "from the running wsd") {
		t.Fatalf("backup while serving: %s", out)
	}
	if fi, err := os.Stat(bk); err != nil || fi.Size() == 0 {
		t.Fatalf("backup file: %v", err)
	}
}
