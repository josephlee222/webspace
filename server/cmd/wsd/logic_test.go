package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/store"
	"github.com/josephlee222/webspace/server/internal/testspace"
)

func logicSpace(t *testing.T) string {
	t.Helper()
	data := t.TempDir()
	testspace.Write(t, data, map[string]string{
		"s/space.json": `{"format":"webspace/1","title":"S","scene":{"url":"scene.glb"},"logic":"logic.json"}`,
		"s/scene.glb":  string(testspace.GLB(`{"asset":{"version":"2.0"}}`)),
		"s/logic.json": `{"format":"webspace-logic/1","interactables":{"button":{"at":[0,0,0]}}}`,
		"s/logic/rules.json": `{"format":"webspace-rules/1","vars":{"presses":0},
			"rules":[{"when":"interact","target":"button","do":[{"add":"presses"}]}]}`,
	})
	return filepath.Join(data, "s")
}

func TestLogicTestCommand(t *testing.T) {
	dir := logicSpace(t)
	script := filepath.Join(t.TempDir(), "s.json")
	write := func(s string) {
		if err := os.WriteFile(script, []byte(s), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write(`{"steps":[{"join":"ann"},{"move":"ann","to":[0,0,1]},{"interact":"button","who":"ann"},{"expect":{"presses":1}}]}`)
	var out, errb bytes.Buffer
	if code := run([]string{"logic", "test", dir, script}, &out, &errb); code != 0 {
		t.Fatalf("exit %d: %s%s", code, out.String(), errb.String())
	}
	if !strings.Contains(out.String(), "vars.presses = 1") || !strings.HasSuffix(out.String(), "ok\n") {
		t.Errorf("stdout %q", out.String())
	}

	write(`{"steps":[{"expect":{"presses":2}}]}`)
	out.Reset()
	if code := run([]string{"logic", "test", dir, script}, &out, &errb); code != 1 {
		t.Fatalf("failed expectation: exit %d", code)
	}
	if !strings.Contains(out.String(), "FAIL presses: got 0, want 2") {
		t.Errorf("stdout %q", out.String())
	}

	if code := run([]string{"logic", "test", dir}, &out, &errb); code != 2 {
		t.Errorf("missing script: exit %d", code)
	}
	errb.Reset()
	if code := run([]string{"validate", dir}, &out, &errb); code != 0 {
		t.Errorf("validate: exit %d: %s", code, errb.String())
	}
}

func TestValidateSaved(t *testing.T) {
	data := t.TempDir()
	testspace.Write(t, data, map[string]string{
		"farm/space.json": `{"format":"webspace/1","title":"F","scene":{"url":"scene.glb"},"logic":"logic.json"}`,
		"farm/scene.glb":  string(testspace.GLB(`{"asset":{"version":"2.0"}}`)),
		"farm/logic.json": `{"format":"webspace-logic/1"}`,
		"farm/logic/rules.json": `{"format":"webspace-rules/1","vars":{"count":0,"total":0},"player_vars":{"cash":0},
			"saved":["count","total","cash"],"saved_renames":{"money":"cash"}}`,
	})
	dir := filepath.Join(data, "farm")
	db := filepath.Join(t.TempDir(), "logic.db")
	st, err := store.Open(db, false)
	if err != nil {
		t.Fatal(err)
	}
	err = st.Batch([]store.Op{
		store.Put(saved.RoomPrefix("/farm")+"count", []byte(`"x"`)),
		store.Put(saved.RoomPrefix("/farm")+"total", []byte(`3`)),
		store.Put(saved.PlayerPrefix("/farm")+"abc", []byte(`{"name":"A","seen":1,"vars":{"money":4}}`)),
	})
	st.Close()
	if err != nil {
		t.Fatal(err)
	}
	var out, errb bytes.Buffer
	if code := run([]string{"validate", "--saved", db, dir}, &out, &errb); code != 0 {
		t.Fatalf("exit %d: %s", code, errb.String())
	}
	for _, want := range []string{
		"saved data of /farm: room variable: reset count (stored a text, rules start with a number)",
		"saved data of /farm: player variable: rename money -> cash (1 of 1 players)",
	} {
		if !strings.Contains(out.String(), want) {
			t.Errorf("missing %q in\n%s", want, out.String())
		}
	}
	out.Reset()
	if code := run([]string{"validate", "--saved", db, "--as", "/elsewhere", dir}, &out, &errb); code != 0 ||
		!strings.Contains(out.String(), "saved data of /elsewhere: nothing changes") {
		t.Errorf("--as: exit %d, %s", code, out.String())
	}
	if code := run([]string{"validate", "--saved", filepath.Join(t.TempDir(), "none.db"), dir}, &out, &errb); code != 1 {
		t.Errorf("missing store: exit %d", code)
	}
}

// A saved game across restarts, days and instances (v0.3 M14-B), through
// wsd logic test.
func TestLogicTestSavedGame(t *testing.T) {
	data := t.TempDir()
	testspace.Write(t, data, map[string]string{
		"farm/space.json": `{"format":"webspace/1","title":"F","scene":{"url":"scene.glb"},"logic":"logic.json"}`,
		"farm/scene.glb":  string(testspace.GLB(`{"asset":{"version":"2.0"}}`)),
		"farm/logic.json": `{"format":"webspace-logic/1","interactables":{"plant":{"at":[0,0,0]}}}`,
		"farm/logic/rules.json": `{"format":"webspace-rules/1", "time_zone": "Asia/Singapore",
		  "vars": {"harvests": 0, "plots": {}},
		  "player_vars": {"coins": 50, "last_day": -1, "visits": 0},
		  "timers": ["grow"],
		  "saved": ["harvests", "plots", "coins", "last_day", "visits", "grow"],
		  "rules": [
		    {"when": "player.join", "do": [
		      {"add_player": "visits"},
		      {"if": "event.first", "then": [{"toast": "Welcome {{player.name}}", "to": "player.id"}]},
		      {"if": "player.last_day != today()", "then": [{"add_player": "coins", "by": 10}, {"set_player": "last_day", "to": "today()"}]}]},
		    {"when": "interact", "target": "plant", "do": [
		      {"put": "plots", "key": "player.key", "value": {"crop": "carrot", "owner": ""}},
		      {"set_at": "plots", "at": ["player.key", "'owner'"], "to": "player.name"},
		      {"start_timer": "grow", "key": "player.key", "seconds": 180}]},
		    {"when": "timer.done", "timer": "grow", "do": [
		      {"set_at": "plots", "at": ["event.key", "'crop'"], "to": "'ready'"}, {"add": "harvests"}]}
		  ]}`,
	})
	dir := filepath.Join(data, "farm")
	script := filepath.Join(t.TempDir(), "s.json")
	err := os.WriteFile(script, []byte(`{"steps": [
	  {"join": "ann"},
	  {"expect": {"player.coins": 60, "player.visits": 1, "len(player.key)": 12}, "who": "ann"},
	  {"move": "ann", "to": [0, 0, 1]},
	  {"interact": "plant", "who": "ann"},
	  {"expect": {"timer.running('grow', player.key)": true, "timer.left('grow', player.key)": 180,
	    "count(plots)": 1, "values(plots)[0].owner": "ann", "time_text(3725)": "1 h 2 min"}, "who": "ann"},
	  {"clock": 200, "note": "the server is off for 200 s"},
	  {"restart": true},
	  {"wait": 0.05},
	  {"expect": {"harvests": 1, "values(plots)[0].crop": "ready", "saved.harvests": 1}},
	  {"join": "ann"},
	  {"expect": {"player.coins": 60, "player.visits": 2, "saved.ann.visits": 2}, "who": "ann"},
	  {"leave": "ann"},
	  {"clock": 86400},
	  {"join": "ann"},
	  {"expect": {"player.coins": 70, "saved_ranking('coins', 3)[0].name": "ann"}, "who": "ann"},
	  {"instance": 2},
	  {"join": "bob"},
	  {"expect": {"harvests": 1}},
	  {"instance": 1},
	  {"move": "ann", "to": [0, 0, 1]},
	  {"interact": "plant", "who": "ann"},
	  {"wait": 0.1},
	  {"instance": 2},
	  {"expect": {"values(plots)[0].crop": "carrot"}}
	]}`), 0o644)
	if err != nil {
		t.Fatal(err)
	}
	var out, errb bytes.Buffer
	if code := run([]string{"logic", "test", dir, script}, &out, &errb); code != 0 {
		t.Fatalf("exit %d:\n%s%s", code, out.String(), errb.String())
	}
	for _, want := range []string{`toast to ann: "Welcome ann"`, "restart", "timer.grow["} {
		if !strings.Contains(out.String(), want) {
			t.Errorf("no %q in\n%s", want, out.String())
		}
	}
	if strings.Count(out.String(), "Welcome ann") != 1 {
		t.Errorf("welcomed more than once:\n%s", out.String())
	}
}
