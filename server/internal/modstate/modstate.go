// Package modstate keeps what moderators and the admin decided about
// people (0.4.0 R-A): bans, roles granted at run time and space mutes. With
// a store they outlast a restart (they ride in the saved data file and its
// backups); without one they live in memory.
//
// Keys in the store (beside the saved package's r/p/t kinds):
//
//	m\x00b\x00<key>                ban, JSON Ban
//	m\x00g\x00<key>                role grant, JSON Grant
//	m\x00m\x00<space>\x00<key>     space mute, JSON Mute
//
// Every check reads memory; writes go to memory and then the store. The
// store opens on first use (it is the saved data file, opened lazily); a
// store that cannot open leaves the state working in memory, and what was
// decided meanwhile is written once it opens.
package modstate

import (
	"encoding/json"
	"errors"
	"log/slog"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/josephlee222/webspace/server/internal/store"
)

// Prefix is the key prefix of everything this package stores.
const Prefix = "m\x00"

const (
	banPrefix   = Prefix + "b\x00"
	grantPrefix = Prefix + "g\x00"
	mutePrefix  = Prefix + "m\x00"
)

// Limits keep a flood of decisions from growing memory without bound.
const (
	MaxBans   = 50000
	MaxGrants = 1000
	MaxMutes  = 50000
	// MaxReasonRunes bounds a ban's reason.
	MaxReasonRunes = 200
)

// Roles a grant can give (the same names as wsd.toml [roles]).
const (
	RoleModerator = "moderator"
	RoleOwner     = "owner"
)

// Errors.
var (
	ErrFull     = errors.New("modstate: too many entries")
	ErrBadRole  = errors.New("modstate: role must be moderator or owner")
	ErrEmptyKey = errors.New("modstate: empty key")
)

// Ban keeps a key (and maybe an address) out of every room.
type Ban struct {
	Key     string    `json:"key"`
	Reason  string    `json:"reason,omitempty"`
	By      string    `json:"by,omitempty"`      // who banned: "admin" or a moderator's key
	Address string    `json:"address,omitempty"` // also banned: the key's last client address
	At      time.Time `json:"at"`
	Until   time.Time `json:"until"` // zero: no end
}

// Grant gives a key a role on top of wsd.toml [roles].
type Grant struct {
	Key  string    `json:"key"`
	Role string    `json:"role"`
	By   string    `json:"by,omitempty"`
	At   time.Time `json:"at"`
}

// Mute stops a key's chat in every room of one space.
type Mute struct {
	Space string    `json:"space"`
	Key   string    `json:"key"`
	By    string    `json:"by,omitempty"`
	At    time.Time `json:"at"`
	Until time.Time `json:"until"` // zero: no end
}

func (b Ban) active(now time.Time) bool  { return b.Until.IsZero() || now.Before(b.Until) }
func (m Mute) active(now time.Time) bool { return m.Until.IsZero() || now.Before(m.Until) }

type muteKey struct{ space, key string }

// State is the decisions. Methods are safe for concurrent use.
type State struct {
	open func() (store.Store, error)
	now  func() time.Time
	log  *slog.Logger

	mu     sync.Mutex
	loaded bool // the store's entries are in memory
	bans   map[string]Ban
	addrs  map[string]string // banned address -> the ban's key
	grants map[string]Grant
	mutes  map[muteKey]Mute
	dirty  map[string]bool // keys changed before the store opened
}

// Config sets up a State.
type Config struct {
	// Open gives the store (saved.Registry.Store); nil keeps the state in
	// memory only.
	Open func() (store.Store, error)
	Now  func() time.Time
	Log  *slog.Logger
}

// New makes a State.
func New(c Config) *State {
	if c.Now == nil {
		c.Now = time.Now
	}
	if c.Log == nil {
		c.Log = slog.New(slog.DiscardHandler)
	}
	return &State{open: c.Open, now: c.Now, log: c.Log, bans: map[string]Ban{}, addrs: map[string]string{},
		grants: map[string]Grant{}, mutes: map[muteKey]Mute{}, dirty: map[string]bool{}}
}

// Persistent reports whether decisions outlast a restart (a store is set).
func (s *State) Persistent() bool { return s.open != nil }

// storeLocked opens the store and loads it the first time it can. It
// returns nil when there is no store or it cannot open now.
func (s *State) storeLocked() store.Store {
	if s.open == nil {
		return nil
	}
	st, err := s.open()
	if err != nil || st == nil {
		return nil
	}
	if !s.loaded {
		s.loadLocked(st)
	}
	return st
}

func (s *State) loadLocked(st store.Store) {
	now := s.now()
	var expired []store.Op
	err := st.Scan(Prefix, func(k string, v []byte) error {
		if s.dirty[k] {
			return nil // decided since: memory wins
		}
		switch {
		case strings.HasPrefix(k, banPrefix):
			var b Ban
			if json.Unmarshal(v, &b) != nil || b.Key == "" {
				return nil
			}
			if !b.active(now) {
				expired = append(expired, store.Delete(k))
				return nil
			}
			s.bans[b.Key] = b
			if b.Address != "" {
				s.addrs[b.Address] = b.Key
			}
		case strings.HasPrefix(k, grantPrefix):
			var g Grant
			if json.Unmarshal(v, &g) == nil && g.Key != "" && validRole(g.Role) {
				s.grants[g.Key] = g
			}
		case strings.HasPrefix(k, mutePrefix):
			var m Mute
			if json.Unmarshal(v, &m) != nil || m.Key == "" {
				return nil
			}
			if !m.active(now) {
				expired = append(expired, store.Delete(k))
				return nil
			}
			s.mutes[muteKey{m.Space, m.Key}] = m
		}
		return nil
	})
	if err != nil {
		s.log.Error("moderation state not loaded", "err", err)
		return
	}
	s.loaded = true
	// Write what was decided while the store was closed.
	ops := expired
	for k := range s.dirty {
		ops = append(ops, s.opLocked(k))
	}
	clear(s.dirty)
	if len(ops) > 0 {
		if err := st.Batch(ops); err != nil {
			s.log.Error("moderation state not written", "err", err)
		}
	}
	s.log.Info("moderation state loaded", "bans", len(s.bans), "grants", len(s.grants), "mutes", len(s.mutes))
}

// opLocked is the store write that matches memory for store key k.
func (s *State) opLocked(k string) store.Op {
	var v any
	var ok bool
	switch {
	case strings.HasPrefix(k, banPrefix):
		v, ok = s.bans[strings.TrimPrefix(k, banPrefix)]
	case strings.HasPrefix(k, grantPrefix):
		v, ok = s.grants[strings.TrimPrefix(k, grantPrefix)]
	case strings.HasPrefix(k, mutePrefix):
		space, key, _ := strings.Cut(strings.TrimPrefix(k, mutePrefix), "\x00")
		v, ok = s.mutes[muteKey{space, key}]
	}
	if !ok {
		return store.Delete(k)
	}
	raw, _ := json.Marshal(v)
	return store.Put(k, raw)
}

// writeLocked writes the store keys ks as memory has them now. With no
// open store they are written once it opens; the error says the decision
// holds only until a restart.
func (s *State) writeLocked(ks ...string) error {
	if s.open == nil {
		return nil
	}
	st := s.storeLocked()
	if st == nil {
		for _, k := range ks {
			s.dirty[k] = true
		}
		return errors.New("saved data store not open: this holds until wsd restarts")
	}
	ops := make([]store.Op, len(ks))
	for i, k := range ks {
		ops[i] = s.opLocked(k)
	}
	if err := st.Batch(ops); err != nil {
		for _, k := range ks {
			s.dirty[k] = true
		}
		return err
	}
	return nil
}

// touch loads the store before a read, so a restart's decisions apply to
// the first join.
func (s *State) touchLocked() {
	if !s.loaded {
		s.storeLocked()
	}
}

// Ban bans b.Key (At defaults to now) and replaces an earlier ban of it.
// The ban applies even when the error says it could not be saved.
func (s *State) Ban(b Ban) error {
	if b.Key == "" {
		return ErrEmptyKey
	}
	if b.At.IsZero() {
		b.At = s.now()
	}
	b.Reason = clip(b.Reason, MaxReasonRunes)
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	old, had := s.bans[b.Key]
	if !had && len(s.bans) >= MaxBans {
		return ErrFull
	}
	if had && old.Address != "" && s.addrs[old.Address] == b.Key {
		delete(s.addrs, old.Address)
	}
	s.bans[b.Key] = b
	if b.Address != "" {
		s.addrs[b.Address] = b.Key
	}
	return s.writeLocked(banPrefix + b.Key)
}

// Unban lifts key's ban (and the address ban made with it); false when
// there was none.
func (s *State) Unban(key string) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	b, ok := s.bans[key]
	if !ok {
		return false, nil
	}
	s.dropBanLocked(b)
	return true, s.writeLocked(banPrefix + key)
}

func (s *State) dropBanLocked(b Ban) {
	delete(s.bans, b.Key)
	if b.Address != "" && s.addrs[b.Address] == b.Key {
		delete(s.addrs, b.Address)
	}
}

// Banned returns key's active ban.
func (s *State) Banned(key string) (Ban, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	return s.banLocked(key)
}

func (s *State) banLocked(key string) (Ban, bool) {
	b, ok := s.bans[key]
	if !ok {
		return Ban{}, false
	}
	if !b.active(s.now()) {
		s.dropBanLocked(b)
		_ = s.writeLocked(banPrefix + key)
		return Ban{}, false
	}
	return b, true
}

// BannedAddr returns the active ban that covers a client address.
func (s *State) BannedAddr(addr string) (Ban, bool) {
	if addr == "" {
		return Ban{}, false
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	key, ok := s.addrs[addr]
	if !ok {
		return Ban{}, false
	}
	return s.banLocked(key)
}

// Bans lists the active bans, newest first (never nil).
func (s *State) Bans() []Ban {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	out := make([]Ban, 0, len(s.bans))
	for k := range s.bans {
		if b, ok := s.banLocked(k); ok {
			out = append(out, b)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].At.Equal(out[j].At) {
			return out[i].At.After(out[j].At)
		}
		return out[i].Key < out[j].Key
	})
	return out
}

func validRole(r string) bool { return r == RoleModerator || r == RoleOwner }

// Grant gives g.Key the role g.Role (At defaults to now).
func (s *State) Grant(g Grant) error {
	if g.Key == "" {
		return ErrEmptyKey
	}
	if !validRole(g.Role) {
		return ErrBadRole
	}
	if g.At.IsZero() {
		g.At = s.now()
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	if _, had := s.grants[g.Key]; !had && len(s.grants) >= MaxGrants {
		return ErrFull
	}
	s.grants[g.Key] = g
	return s.writeLocked(grantPrefix + g.Key)
}

// Revoke takes back key's granted role; false when it had none.
func (s *State) Revoke(key string) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	if _, ok := s.grants[key]; !ok {
		return false, nil
	}
	delete(s.grants, key)
	return true, s.writeLocked(grantPrefix + key)
}

// Role is key's granted role, "" for none.
func (s *State) Role(key string) string {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	return s.grants[key].Role
}

// Grants lists the granted roles by key (never nil).
func (s *State) Grants() []Grant {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	out := make([]Grant, 0, len(s.grants))
	for _, g := range s.grants {
		out = append(out, g)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Key < out[j].Key })
	return out
}

func muteStoreKey(space, key string) string { return mutePrefix + space + "\x00" + key }

// Mute stops m.Key's chat in m.Space (At defaults to now).
func (s *State) Mute(m Mute) error {
	if m.Key == "" || m.Space == "" {
		return ErrEmptyKey
	}
	if m.At.IsZero() {
		m.At = s.now()
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	k := muteKey{m.Space, m.Key}
	if _, had := s.mutes[k]; !had && len(s.mutes) >= MaxMutes {
		return ErrFull
	}
	s.mutes[k] = m
	return s.writeLocked(muteStoreKey(m.Space, m.Key))
}

// Unmute lifts key's mute in space; false when there was none.
func (s *State) Unmute(space, key string) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	k := muteKey{space, key}
	if _, ok := s.mutes[k]; !ok {
		return false, nil
	}
	delete(s.mutes, k)
	return true, s.writeLocked(muteStoreKey(space, key))
}

// Muted reports whether key's chat is muted in space now.
func (s *State) Muted(space, key string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	_, ok := s.muteLocked(muteKey{space, key})
	return ok
}

func (s *State) muteLocked(k muteKey) (Mute, bool) {
	m, ok := s.mutes[k]
	if !ok {
		return Mute{}, false
	}
	if !m.active(s.now()) {
		delete(s.mutes, k)
		_ = s.writeLocked(muteStoreKey(k.space, k.key))
		return Mute{}, false
	}
	return m, true
}

// Mutes lists the active mutes by space and key (never nil).
func (s *State) Mutes() []Mute {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.touchLocked()
	out := make([]Mute, 0, len(s.mutes))
	for k := range s.mutes {
		if m, ok := s.muteLocked(k); ok {
			out = append(out, m)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Space != out[j].Space {
			return out[i].Space < out[j].Space
		}
		return out[i].Key < out[j].Key
	})
	return out
}

func clip(s string, n int) string {
	s = strings.TrimSpace(s)
	r := []rune(s)
	if len(r) > n {
		return string(r[:n])
	}
	return s
}
