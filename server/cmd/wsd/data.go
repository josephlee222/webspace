package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/admin"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/store"
)

const dataUsage = `usage: wsd data [--config FILE | --store FILE] COMMAND
  list                          spaces with saved data and their sizes
  players SPACE [SEARCH]        a space's saved players (name or key id)
  show SPACE [KEY]              a space's room values, or one player's
  export SPACE [FILE]           write a space's saved data as JSON (- or no FILE: stdout)
  import SPACE FILE [--replace] read an export into SPACE (--replace drops what it saved first)
  reset SPACE [--player KEY] --yes
                                delete a space's saved data, or one player's
  backup FILE                   copy the whole store to FILE
  canvas list|export|clear ...  saved build canvases and slots (wsd data canvas for help)
While wsd runs it holds the store: use its admin page (Saved data), or
stop it. export and backup then go through the local admin page.
`

// dataCmd runs "wsd data ...": saved data tools for people who run the
// server, on the store file itself (v0.3 M14.13).
func dataCmd(args []string, stdout, stderr io.Writer) int {
	fl := flag.NewFlagSet("data", flag.ContinueOnError)
	fl.SetOutput(stderr)
	fl.Usage = func() { fmt.Fprint(stderr, dataUsage) }
	cfgFile := fl.String("config", "", "wsd.toml whose [store] path to use (default: WSD_CONFIG, then ./wsd.toml)")
	storeFile := fl.String("store", "", "store file (default: [store] path, or "+config.DefaultDataDir+"/logic.db)")
	if err := fl.Parse(args); err != nil {
		return 2
	}
	rest := fl.Args()
	if len(rest) == 0 {
		fl.Usage()
		return 2
	}
	cmd, rest := rest[0], rest[1:]
	flags, rest := splitFlags(rest)

	cfg, err := dataConfig(*cfgFile)
	if err != nil {
		fmt.Fprintln(stderr, "wsd data:", err)
		return 1
	}
	path := *storeFile
	if path == "" {
		path = cfg.Store.Path
	}
	if path == "" {
		fmt.Fprintln(stderr, "wsd data: saved data is off in this config ([store] path is empty)")
		return 1
	}

	need := map[string][2]int{ // command: min, max arguments
		"list": {0, 0}, "players": {1, 2}, "show": {1, 2}, "export": {1, 2},
		"import": {2, 2}, "reset": {1, 1}, "backup": {1, 1}, "canvas": {0, 4},
	}
	n, ok := need[cmd]
	if !ok || len(rest) < n[0] || len(rest) > n[1] {
		fl.Usage()
		return 2
	}
	if cmd == "canvas" && len(rest) < 2 {
		fmt.Fprint(stderr, canvasUsage)
		return 2
	}
	writes := cmd == "import" || cmd == "reset" || (cmd == "canvas" && rest[0] == "clear")
	if _, err := os.Stat(path); errors.Is(err, os.ErrNotExist) && !writes {
		if cmd == "list" {
			fmt.Fprintf(stdout, "nothing saved yet (%s does not exist)\n", path)
			return 0
		}
		fmt.Fprintf(stderr, "wsd data: nothing saved yet (%s does not exist)\n", path)
		return 1
	}
	st, err := store.Open(path, !writes)
	if errors.Is(err, store.ErrLocked) {
		if cmd == "export" || cmd == "backup" {
			return dataViaAdmin(cfg, cmd, rest, stdout, stderr)
		}
		fmt.Fprintf(stderr, "wsd data: %s is in use by a running wsd: use its admin page (/admin, Saved data) or stop it first\n", path)
		return 1
	}
	if err != nil {
		fmt.Fprintln(stderr, "wsd data:", err)
		return 1
	}
	defer st.Close()
	d := saved.NewData(st)

	switch cmd {
	case "list":
		err = dataList(d, stdout)
	case "players":
		q := ""
		if len(rest) > 1 {
			q = rest[1]
		}
		err = dataPlayers(d, rest[0], q, stdout)
	case "show":
		key := ""
		if len(rest) > 1 {
			key = rest[1]
		}
		err = dataShow(d, rest[0], key, stdout)
	case "export":
		err = writeOut(rest, stdout, func(w io.Writer) error { return d.Export(rest[0], w) })
	case "import":
		var f *os.File
		if f, err = os.Open(rest[1]); err == nil {
			var n int
			n, err = d.Import(rest[0], f, flags["replace"] != "")
			f.Close()
			if err == nil {
				fmt.Fprintf(stdout, "imported %d players into %s\n", n, rest[0])
			}
		}
	case "reset":
		if flags["yes"] == "" {
			fmt.Fprintln(stderr, "wsd data: reset deletes saved data for good; add --yes (export it first if you may want it back)")
			return 2
		}
		if key := flags["player"]; key != "" {
			err = d.ResetPlayer(rest[0], key)
		} else {
			err = d.ResetSpace(rest[0])
		}
		if err == nil {
			fmt.Fprintln(stdout, "reset")
		}
	case "canvas":
		return dataCanvas(d, cfg, rest, flags, stdout, stderr)
	case "backup":
		err = writeFile(rest[0], d.Backup)
		if err == nil {
			fmt.Fprintf(stdout, "backed up to %s\n", rest[0])
		}
	}
	if err != nil {
		fmt.Fprintln(stderr, "wsd data:", err)
		return 1
	}
	return 0
}

// splitFlags takes --replace, --yes, --slot, --player KEY and --canvas NAME from anywhere after
// the command (flag.Parse stops at the first argument).
func splitFlags(args []string) (map[string]string, []string) {
	flags := map[string]string{}
	var rest []string
	for i := 0; i < len(args); i++ {
		switch a := strings.TrimLeft(args[i], "-"); {
		case args[i] == "--replace" || args[i] == "--yes" || args[i] == "--slot":
			flags[a] = "1"
		case args[i] == "--canvas" && i+1 < len(args):
			flags["canvas"] = args[i+1]
			i++
		case args[i] == "--player" && i+1 < len(args):
			flags["player"] = args[i+1]
			i++
		case strings.HasPrefix(args[i], "--player="):
			flags["player"] = strings.TrimPrefix(args[i], "--player=")
		default:
			rest = append(rest, args[i])
		}
	}
	return flags, rest
}

// dataConfig loads wsd.toml the way serve finds it. With an explicit
// store file and no config, defaults do.
func dataConfig(file string) (*config.Config, error) {
	if file == "" {
		file = os.Getenv("WSD_CONFIG")
	}
	if file == "" {
		if _, err := os.Stat("wsd.toml"); err == nil {
			file = "wsd.toml"
		}
	}
	if file == "" {
		return config.Default(config.DefaultDataDir), nil
	}
	return config.Load(file)
}

func dataList(d *saved.Data, w io.Writer) error {
	list, err := d.Spaces()
	if err != nil {
		return err
	}
	if len(list) == 0 {
		fmt.Fprintln(w, "nothing saved yet")
		return nil
	}
	fmt.Fprintf(w, "%-24s %10s %8s %6s %7s\n", "SPACE", "SIZE", "PLAYERS", "ROOM", "TIMERS")
	for _, s := range list {
		fmt.Fprintf(w, "%-24s %10s %8d %6d %7d\n", s.Space, humanBytes(s.Bytes), s.Players, s.Room, s.Timers)
	}
	return nil
}

func dataPlayers(d *saved.Data, space, q string, w io.Writer) error {
	list, err := d.Players(space, q)
	if err != nil {
		return err
	}
	if len(list) == 0 {
		fmt.Fprintln(w, "no saved players match")
		return nil
	}
	fmt.Fprintf(w, "%-12s %-24s %-20s %8s\n", "KEY", "NAME", "SEEN (UTC)", "SIZE")
	for _, p := range list {
		fmt.Fprintf(w, "%-12s %-24s %-20s %8s\n", p.Key, p.Name, p.Seen.Format("2006-01-02 15:04"), humanBytes(int64(p.Bytes)))
	}
	if len(list) == saved.MaxResults {
		fmt.Fprintf(w, "(first %d: search to narrow)\n", saved.MaxResults)
	}
	return nil
}

func dataShow(d *saved.Data, space, key string, w io.Writer) error {
	vals, err := d.Values(space, key)
	if err != nil {
		return err
	}
	names := make([]string, 0, len(vals))
	for n := range vals {
		names = append(names, n)
	}
	sort.Strings(names)
	for _, n := range names {
		fmt.Fprintf(w, "%s = %s\n", n, vals[n])
	}
	if len(names) == 0 {
		fmt.Fprintln(w, "no saved values")
	}
	return nil
}

// writeOut writes to rest[1] (a file) or stdout.
func writeOut(rest []string, stdout io.Writer, fn func(io.Writer) error) error {
	if len(rest) < 2 || rest[1] == "-" {
		return fn(stdout)
	}
	return writeFile(rest[1], fn)
}

// writeFile writes through a temporary file, so a failure leaves no half
// file under the name.
func writeFile(path string, fn func(io.Writer) error) error {
	tmp, err := os.CreateTemp(filepath.Dir(path), ".wsd-data-*")
	if err != nil {
		return err
	}
	err = fn(tmp)
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = os.Rename(tmp.Name(), path)
	}
	if err != nil {
		os.Remove(tmp.Name())
	}
	return err
}

// dataViaAdmin fetches an export or backup from the running wsd's admin
// page on this machine (local requests need no token; the config's token
// is sent when it has one).
func dataViaAdmin(cfg *config.Config, cmd string, rest []string, stdout, stderr io.Writer) int {
	if cfg.TLS.Enabled() {
		fmt.Fprintln(stderr, "wsd data: the store is in use by a running wsd (with TLS): download it from its admin page (/admin, Saved data)")
		return 1
	}
	_, port, err := net.SplitHostPort(cfg.Listen)
	if err != nil {
		fmt.Fprintln(stderr, "wsd data: the store is in use by a running wsd, and its listen address is unclear:", err)
		return 1
	}
	u := "http://" + net.JoinHostPort("127.0.0.1", port) + admin.Prefix + "/api/saved/"
	if cmd == "export" {
		u += "export?" + url.Values{"space": {rest[0]}}.Encode()
	} else {
		u += "backup"
	}
	req, _ := http.NewRequest(http.MethodGet, u, nil)
	if cfg.Admin.Token != "" {
		req.Header.Set("Authorization", "Bearer "+cfg.Admin.Token)
	}
	cl := &http.Client{Timeout: 5 * time.Minute}
	res, err := cl.Do(req)
	if err != nil {
		fmt.Fprintf(stderr, "wsd data: the store is in use by a running wsd, and its admin page did not answer: %v\n", err)
		return 1
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		msg, _ := io.ReadAll(io.LimitReader(res.Body, 4<<10))
		fmt.Fprintf(stderr, "wsd data: the running wsd refused (%s): %s\n", res.Status, strings.TrimSpace(string(msg)))
		return 1
	}
	copyBody := func(w io.Writer) error { _, err := io.Copy(w, res.Body); return err }
	if cmd == "export" {
		err = writeOut(rest, stdout, copyBody)
	} else if err = writeFile(rest[0], copyBody); err == nil {
		fmt.Fprintf(stdout, "backed up to %s (from the running wsd)\n", rest[0])
	}
	if err != nil {
		fmt.Fprintln(stderr, "wsd data:", err)
		return 1
	}
	return 0
}

func humanBytes(n int64) string {
	switch {
	case n >= 1<<20:
		return fmt.Sprintf("%.1f MB", float64(n)/(1<<20))
	case n >= 1<<10:
		return fmt.Sprintf("%.1f KB", float64(n)/(1<<10))
	}
	return fmt.Sprintf("%d B", n)
}
