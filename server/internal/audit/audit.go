// Package audit remembers the latest moderation and admin actions (kicks,
// bans, roles, mutes, broadcasts, reloads, saved data changes) for the
// admin page's Recent actions (0.4.0 R.14). It keeps them in memory only:
// wsd's log has every action too, for as long as the host keeps logs.
package audit

import (
	"sync"
	"time"
)

// Keep is how many actions are remembered.
const Keep = 200

// Action is one thing someone did.
type Action struct {
	At time.Time `json:"at"`
	// By says who: "admin", or the name and role of a moderator in the app.
	By string `json:"by"`
	// Kind is a short machine word: kick, ban, unban, role, mute, unmute,
	// broadcast, message, close, reload, report, saved, backup.
	Kind string `json:"kind"`
	// Text says it in words: "Kicked Mosswick from /plaza: spamming chat".
	Text string `json:"text"`
}

// Log is a ring of recent actions; the zero value is ready, nil discards.
// Safe for concurrent use.
type Log struct {
	mu   sync.Mutex
	list []Action // oldest first
	now  func() time.Time
}

// New makes a log; now is for tests (nil: time.Now).
func New(now func() time.Time) *Log {
	if now == nil {
		now = time.Now
	}
	return &Log{now: now}
}

// Add records an action.
func (l *Log) Add(by, kind, text string) {
	if l == nil {
		return
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	now := time.Now
	if l.now != nil {
		now = l.now
	}
	if len(l.list) == Keep {
		copy(l.list, l.list[1:])
		l.list = l.list[:Keep-1]
	}
	l.list = append(l.list, Action{At: now(), By: by, Kind: kind, Text: text})
}

// Recent lists up to n actions, newest first (never nil).
func (l *Log) Recent(n int) []Action {
	out := []Action{}
	if l == nil {
		return out
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	for i := len(l.list) - 1; i >= 0 && len(out) < n; i-- {
		out = append(out, l.list[i])
	}
	return out
}

// Short is a public key as people read it: 7f3a…c19e.
func Short(key string) string {
	if len(key) <= 12 {
		return key
	}
	return key[:4] + "…" + key[len(key)-4:]
}
