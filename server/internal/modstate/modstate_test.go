package modstate

import (
	"errors"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/store"
)

type clock struct{ t time.Time }

func (c *clock) now() time.Time { return c.t }

func newState(st store.Store, c *clock) *State {
	var open func() (store.Store, error)
	if st != nil {
		open = func() (store.Store, error) { return st, nil }
	}
	return New(Config{Open: open, Now: c.now})
}

func TestBansOutlastARestart(t *testing.T) {
	st := store.NewMemory()
	c := &clock{time.Date(2026, 12, 20, 9, 0, 0, 0, time.UTC)}
	s := newState(st, c)
	if err := s.Ban(Ban{Key: "k1", Reason: "spam", By: "admin", Address: "10.0.0.1"}); err != nil {
		t.Fatal(err)
	}
	if err := s.Ban(Ban{Key: "k2", Until: c.t.Add(time.Hour)}); err != nil {
		t.Fatal(err)
	}

	again := newState(st, c) // a restart
	b, ok := again.Banned("k1")
	if !ok || b.Reason != "spam" || b.By != "admin" || !b.Until.IsZero() {
		t.Fatalf("k1 ban after restart = %+v %v", b, ok)
	}
	if _, ok := again.BannedAddr("10.0.0.1"); !ok {
		t.Fatal("address ban lost")
	}
	if _, ok := again.Banned("k2"); !ok {
		t.Fatal("k2 ban lost")
	}
	c.t = c.t.Add(2 * time.Hour)
	if _, ok := again.Banned("k2"); ok {
		t.Fatal("k2 ban outlived its end")
	}
	if v, _ := st.Get(banPrefix + "k2"); v != nil {
		t.Fatal("expired ban still stored")
	}
	if got := again.Bans(); len(got) != 1 || got[0].Key != "k1" {
		t.Fatalf("Bans = %+v", got)
	}
	if ok, err := again.Unban("k1"); !ok || err != nil {
		t.Fatal(ok, err)
	}
	if _, ok := newState(st, c).BannedAddr("10.0.0.1"); ok {
		t.Fatal("unban left the address banned")
	}
}

func TestReBanMovesTheAddress(t *testing.T) {
	c := &clock{time.Unix(1000, 0)}
	s := newState(nil, c)
	_ = s.Ban(Ban{Key: "k", Address: "a1"})
	_ = s.Ban(Ban{Key: "k", Address: "a2"})
	if _, ok := s.BannedAddr("a1"); ok {
		t.Fatal("old address still banned")
	}
	if _, ok := s.BannedAddr("a2"); !ok {
		t.Fatal("new address not banned")
	}
}

func TestGrantsAndMutes(t *testing.T) {
	st := store.NewMemory()
	c := &clock{time.Unix(1000, 0)}
	s := newState(st, c)
	if err := s.Grant(Grant{Key: "k", Role: "admin"}); !errors.Is(err, ErrBadRole) {
		t.Fatalf("bad role: %v", err)
	}
	if err := s.Grant(Grant{Key: "k", Role: RoleModerator, By: "admin"}); err != nil {
		t.Fatal(err)
	}
	if err := s.Mute(Mute{Space: "/plaza", Key: "k", Until: c.t.Add(time.Minute)}); err != nil {
		t.Fatal(err)
	}
	again := newState(st, c)
	if again.Role("k") != RoleModerator || len(again.Grants()) != 1 {
		t.Fatal("grant lost")
	}
	if !again.Muted("/plaza", "k") || again.Muted("/farm", "k") {
		t.Fatal("mute is per space")
	}
	c.t = c.t.Add(time.Minute)
	if again.Muted("/plaza", "k") || len(again.Mutes()) != 0 {
		t.Fatal("mute outlived its end")
	}
	if ok, _ := again.Revoke("k"); !ok || again.Role("k") != "" {
		t.Fatal("revoke")
	}
}

func TestStoreThatOpensLater(t *testing.T) {
	st := store.NewMemory()
	var fail error = errors.New("locked")
	s := New(Config{Open: func() (store.Store, error) {
		if fail != nil {
			return nil, fail
		}
		return st, nil
	}})
	if err := s.Ban(Ban{Key: "k"}); err == nil {
		t.Fatal("want a not-saved warning")
	}
	if _, ok := s.Banned("k"); !ok {
		t.Fatal("ban must apply in memory")
	}
	fail = nil
	if _, ok := s.Banned("k"); !ok {
		t.Fatal("ban lost when the store opened")
	}
	if v, _ := st.Get(banPrefix + "k"); v == nil {
		t.Fatal("ban not written once the store opened")
	}
}

func TestListsAreNeverNil(t *testing.T) {
	s := New(Config{})
	if s.Bans() == nil || s.Grants() == nil || s.Mutes() == nil {
		t.Fatal("nil list")
	}
	if s.Persistent() {
		t.Fatal("memory state says persistent")
	}
}
