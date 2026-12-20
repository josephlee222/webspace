// Package health serves GET /healthz (0.4.0 R.5) for container hosts and
// uptime checks: 200 when wsd can serve, 503 when it cannot.
//
//	{"ok": true, "version": "0.4.0", "store": "ok", "stalled": []}
//
// It checks that the saved data store did not fail to open (when wsd has
// one; asking never creates the file) and that no
// open room has gone StallAfter without a tick. It needs no token and says
// nothing private: no keys, paths or space names beyond stuck rooms.
package health

import (
	"encoding/json"
	"net/http"
)

// Path is where the check is served.
const Path = "/healthz"

// Config wires the checks.
type Config struct {
	Version string
	// Stalled lists stuck rooms (room.Manager.Stalled); nil: not checked.
	Stalled func() []string
	// Store says why the saved data store failed to open, nil when it is
	// fine (saved.Registry.OpenError); nil: wsd keeps no saved data.
	Store func() error
}

// Answer is the body of GET /healthz.
type Answer struct {
	OK      bool     `json:"ok"`
	Version string   `json:"version"`
	Store   string   `json:"store"` // "ok", "off" or the error
	Stalled []string `json:"stalled"`
}

// Check runs the checks.
func Check(c Config) Answer {
	a := Answer{OK: true, Version: c.Version, Store: "off", Stalled: []string{}}
	if c.Store != nil {
		if err := c.Store(); err != nil {
			a.OK, a.Store = false, err.Error()
		} else {
			a.Store = "ok"
		}
	}
	if c.Stalled != nil {
		if s := c.Stalled(); len(s) > 0 {
			a.OK, a.Stalled = false, s
		}
	}
	return a
}

// Handler answers the check.
func Handler(c Config) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		a := Check(c)
		code := http.StatusOK
		if !a.OK {
			code = http.StatusServiceUnavailable
		}
		h := w.Header()
		h.Set("Content-Type", "application/json")
		h.Set("Cache-Control", "no-store")
		w.WriteHeader(code)
		if r.Method != http.MethodHead {
			_ = json.NewEncoder(w).Encode(a)
		}
	})
}
