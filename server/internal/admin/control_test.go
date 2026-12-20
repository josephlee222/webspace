package admin

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestRoomControlsAndRecentActions(t *testing.T) {
	h, f := newTest(t, "")
	hdr := map[string]string{CSRFHeader: "1"}
	post := func(path, body string) int {
		t.Helper()
		return do(h, "POST", "/admin/api/"+path, local, body, hdr).Code
	}
	if c := post("message", `{"space":"/plaza","instance":1,"id":3,"name":"Ana","text":"Please stop"}`); c != 200 {
		t.Fatalf("message: %d", c)
	}
	if c := post("message", `{"space":"/plaza","instance":1,"text":"Room note"}`); c != 200 {
		t.Fatalf("room message: %d", c)
	}
	if c := post("message", `{"space":"/plaza","instance":9,"text":"x"}`); c != 404 {
		t.Fatalf("no room: %d", c)
	}
	if c := post("message", `{"space":"/plaza","instance":1,"text":"  "}`); c != 400 {
		t.Fatalf("empty text: %d", c)
	}
	if c := post("close", `{"space":"/plaza","instance":1,"reason":"maintenance"}`); c != 200 {
		t.Fatalf("close: %d", c)
	}
	if c := post("kick", `{"space":"/plaza","instance":1,"id":3,"name":"Ana","reason":"spamming chat"}`); c != 200 {
		t.Fatalf("kick: %d", c)
	}
	if c := post("ban", `{"key":"`+testKey+`","minutes":1440,"name":"Ana","reason":"harassment"}`); c != 200 {
		t.Fatalf("ban: %d", c)
	}
	if len(f.messages) != 2 || f.messages[0].ID != 3 || f.messages[1].ID != 0 {
		t.Fatalf("messages %+v", f.messages)
	}
	if len(f.closed) != 1 || f.closed[0].Reason != "maintenance" || f.kicked[0].Reason != "spamming chat" {
		t.Fatalf("closed %+v kicked %+v", f.closed, f.kicked)
	}
	w := do(h, "GET", "/admin/api/actions", local, "", nil)
	var acts []struct{ By, Kind, Text string }
	if err := json.Unmarshal(w.Body.Bytes(), &acts); err != nil || len(acts) != 5 {
		t.Fatalf("actions %s (%v)", w.Body, err)
	}
	want := []string{"Banned Ana for 1 day: harassment", "Kicked Ana from /plaza #1: spamming chat",
		"Closed /plaza #1: maintenance", "Messaged /plaza #1: Room note", "Messaged Ana in /plaza #1: Please stop"}
	for i, a := range acts {
		if a.Text != want[i] || a.By != "admin" {
			t.Errorf("action %d: %+v, want %q", i, a, want[i])
		}
	}
}

func TestStatusForTheOverview(t *testing.T) {
	h, _ := newTest(t, "")
	h.cfg.TickRate = 20
	h.cfg.Players = func(string) int { return 2 }
	h.cfg.Summary = func(p string) (SpaceSummary, bool) {
		return SpaceSummary{Title: "Vault", Thumbnail: "/vault/thumb.jpg", Bytes: 1234}, true
	}
	h.cfg.Preview = func() ([]string, error) { return []string{"Adds /yard (folder yard)"}, nil }
	w := do(h, "GET", "/admin/api/status", local, "", nil)
	for _, want := range []string{`"peak_today":4`, `"tick_budget_ms":50`, `"title":"Vault"`, `"bytes":1234`, `"players":2`} {
		if !strings.Contains(w.Body.String(), want) {
			t.Errorf("status lacks %s: %s", want, w.Body)
		}
	}
	if strings.Contains(w.Body.String(), "hunter2") {
		t.Fatal("status shows a password")
	}
	w = do(h, "GET", "/admin/api/reload/preview", local, "", nil)
	if !strings.Contains(w.Body.String(), `"changes":["Adds /yard (folder yard)"]`) || !strings.Contains(w.Body.String(), `"available":true`) {
		t.Fatalf("preview: %s", w.Body)
	}
}
