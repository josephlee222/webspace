package admin

import (
	"fmt"
	"net/http"
	"runtime"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/josephlee222/webspace/server/internal/httpjson"
)

// StatsSource is the room side of the stats (room.Manager).
type StatsSource interface {
	TickTimes() (p50, p95 time.Duration)
	LogicErrors() uint64
}

// Stats is GET /admin/api/stats (0.4.0 R.8): how the server is doing now.
type Stats struct {
	Players        int     `json:"players"`
	Rooms          int     `json:"rooms"`
	TickMsP50      float64 `json:"tick_ms_p50"`
	TickMsP95      float64 `json:"tick_ms_p95"`
	BytesPerSecond float64 `json:"bytes_per_second"` // snapshot bytes sent, since the last ask
	SnapshotBytes  uint64  `json:"snapshot_bytes"`   // since start
	Ticks          uint64  `json:"ticks"`
	LogicErrors    uint64  `json:"logic_errors"` // since start
	StoreBytes     int64   `json:"store_bytes"`
	LastBackup     string  `json:"last_backup,omitempty"` // RFC 3339
	UptimeSeconds  int64   `json:"uptime_seconds"`
	HeapBytes      uint64  `json:"heap_bytes"`
	Goroutines     int     `json:"goroutines"`
}

// rateSample remembers the last snapshot byte count asked for, for
// bytes_per_second.
type rateSample struct {
	mu   sync.Mutex
	at   time.Time
	sent uint64
	rate float64
}

// per returns bytes a second since the last call (the last rate when
// asked again within a second).
func (r *rateSample) per(now time.Time, sent uint64, started time.Time) float64 {
	r.mu.Lock()
	defer r.mu.Unlock()
	from, base := r.at, r.sent
	if from.IsZero() {
		from, base = started, 0
	}
	if dt := now.Sub(from).Seconds(); dt >= 1 && sent >= base {
		r.rate = float64(sent-base) / dt
		r.at, r.sent = now, sent
	}
	return r.rate
}

func (h *Handler) collectStats() Stats {
	var ms runtime.MemStats
	runtime.ReadMemStats(&ms)
	now := h.cfg.Now()
	st := Stats{
		UptimeSeconds: int64(now.Sub(h.started) / time.Second),
		HeapBytes:     ms.HeapAlloc,
		Goroutines:    runtime.NumGoroutine(),
	}
	for _, d := range h.cfg.Rooms.Details() {
		st.Rooms++
		st.Players += len(d.Users)
	}
	st.Ticks, st.SnapshotBytes = h.cfg.Rooms.Counters()
	st.BytesPerSecond = h.rate.per(now, st.SnapshotBytes, h.started)
	if h.cfg.Stats != nil {
		p50, p95 := h.cfg.Stats.TickTimes()
		st.TickMsP50, st.TickMsP95 = ms3(p50), ms3(p95)
		st.LogicErrors = h.cfg.Stats.LogicErrors()
	}
	if h.cfg.Saved != nil {
		in := h.cfg.Saved.Info()
		st.StoreBytes, st.LastBackup = in.Bytes, in.LastBackup
	}
	return st
}

func ms3(d time.Duration) float64 {
	return float64(d.Microseconds()) / 1000
}

func (h *Handler) stats(w http.ResponseWriter, _ *http.Request) {
	httpjson.Write(w, http.StatusOK, h.collectStats())
}

// metrics serves the stats as Prometheus text at /admin/metrics, behind
// the same access as the rest (scrape with Authorization: Bearer <token>).
func (h *Handler) metrics(w http.ResponseWriter, _ *http.Request) {
	st := h.collectStats()
	var b strings.Builder
	gauge := func(name, help string, v any) {
		fmt.Fprintf(&b, "# HELP wsd_%s %s\n# TYPE wsd_%s gauge\nwsd_%s %v\n", name, help, name, name, v)
	}
	counter := func(name, help string, v any) {
		fmt.Fprintf(&b, "# HELP wsd_%s %s\n# TYPE wsd_%s counter\nwsd_%s %v\n", name, help, name, name, v)
	}
	gauge("players", "People in rooms.", st.Players)
	gauge("rooms", "Open rooms.", st.Rooms)
	gauge("tick_seconds_p50", "Median room tick time.", st.TickMsP50/1000)
	gauge("tick_seconds_p95", "95th percentile room tick time.", st.TickMsP95/1000)
	counter("ticks_total", "Room ticks run.", st.Ticks)
	counter("snapshot_bytes_total", "Snapshot bytes queued to clients.", st.SnapshotBytes)
	counter("logic_errors_total", "Logic errors logged.", st.LogicErrors)
	gauge("store_bytes", "Saved data file size.", st.StoreBytes)
	gauge("heap_bytes", "Go heap in use.", st.HeapBytes)
	gauge("goroutines", "Goroutines.", st.Goroutines)
	gauge("uptime_seconds", "Seconds since wsd started.", st.UptimeSeconds)
	w.Header().Set("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
	_, _ = w.Write([]byte(b.String()))
}

// BroadcastRequest is POST /admin/api/broadcast: a server chat line to
// every room, or the rooms of Space.
type BroadcastRequest struct {
	Text  string `json:"text"`
	Space string `json:"space,omitempty"`
}

// MaxBroadcastRunes is the longest broadcast (a chat line's limit).
const MaxBroadcastRunes = 500

func (h *Handler) broadcast(w http.ResponseWriter, r *http.Request) {
	var q BroadcastRequest
	if !readJSON(w, r, &q) {
		return
	}
	text := strings.TrimSpace(q.Text)
	if text == "" || utf8.RuneCountInString(text) > MaxBroadcastRunes {
		http.Error(w, "text must be 1 to 500 characters", http.StatusBadRequest)
		return
	}
	if h.cfg.Broadcast == nil {
		http.Error(w, "broadcast is not available", http.StatusNotImplemented)
		return
	}
	n := h.cfg.Broadcast(q.Space, text)
	h.cfg.Log.Info("admin: broadcast", "space", q.Space, "rooms", n, "text", text, "remote", r.RemoteAddr)
	where := "every room"
	if q.Space != "" {
		where = q.Space
	}
	h.cfg.Audit.Add("admin", "broadcast", fmt.Sprintf("Message to %s: %s", where, clip(text, 80)))
	httpjson.Write(w, http.StatusOK, map[string]any{"ok": true, "rooms": n})
}
