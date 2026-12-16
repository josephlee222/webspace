package main

import (
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/site"
	"github.com/josephlee222/webspace/server/internal/testspace"
)

// TestCrashReportsOnlyWhenEnabled: POST /api/crash stores a report only
// when [crash] enables it; otherwise wsd does not answer it.
func TestCrashReportsOnlyWhenEnabled(t *testing.T) {
	dir := t.TempDir()
	testspace.Space(t, dir, "plaza", "Plaza")
	log := slog.New(slog.DiscardHandler)
	h, err := site.New(log, "", dir)
	if err != nil {
		t.Fatal(err)
	}
	reports := filepath.Join(t.TempDir(), "crash")
	for _, on := range []bool{false, true} {
		handler, rooms, err := newHandler(log, h, config.Realtime{}, config.Admin{},
			config.Crash{Enabled: on, Dir: reports, MaxReports: 10, PerHour: 10})
		if err != nil {
			t.Fatal(err)
		}
		srv := httptest.NewServer(handler)
		resp, err := http.Post(srv.URL+"/api/crash", "application/json", strings.NewReader(`{"reason":"test"}`))
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		files, _ := os.ReadDir(reports)
		if on && (resp.StatusCode != http.StatusCreated || len(files) != 1) {
			t.Errorf("enabled: status %d, %d files", resp.StatusCode, len(files))
		}
		if !on && (resp.StatusCode < 400 || len(files) != 0) {
			t.Errorf("disabled: status %d, %d files", resp.StatusCode, len(files))
		}
		rooms.Close()
		srv.Close()
	}
}
