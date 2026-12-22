package ratelimit

import (
	"strconv"
	"testing"
	"time"
)

type clock struct{ t time.Time }

func (c *clock) now() time.Time      { return c.t }
func (c *clock) add(d time.Duration) { c.t = c.t.Add(d) }
func newClock() *clock               { return &clock{t: time.Unix(1_700_000_000, 0)} }
func allowN(b *Buckets, key string, n int) (ok int) {
	for range n {
		if a, _ := b.Allow(key); a {
			ok++
		}
	}
	return ok
}

func TestBucketsBurstThenRate(t *testing.T) {
	c := newClock()
	b := NewBuckets(30, 5)
	b.now = c.now
	if got := allowN(b, "a", 10); got != 5 {
		t.Fatalf("burst: %d allowed, want 5", got)
	}
	ok, retry := b.Allow("a")
	if ok || retry <= 0 || retry > 2*time.Second {
		t.Fatalf("empty bucket: ok=%v retry=%v, want refusal with about 2 s", ok, retry)
	}
	// Another key is not affected.
	if got := allowN(b, "b", 5); got != 5 {
		t.Fatalf("other key: %d allowed, want 5", got)
	}
	c.add(10 * time.Second) // 30 a minute: 5 tokens back
	if got := allowN(b, "a", 10); got != 5 {
		t.Fatalf("after 10 s: %d allowed, want 5", got)
	}
}

func TestBucketsStayBounded(t *testing.T) {
	c := newClock()
	b := NewBuckets(60, 2)
	b.now = c.now
	for i := range MaxKeys {
		b.Allow(strconv.Itoa(i))
	}
	c.add(time.Minute) // every bucket has refilled
	b.Allow("new")
	if n := len(b.m); n != 1 {
		t.Fatalf("%d buckets kept, want only the new one", n)
	}
}

func TestBackoffLocksAndDoubles(t *testing.T) {
	c := newClock()
	b := NewBackoff(3, time.Minute, 8*time.Minute)
	b.now = c.now
	for i := range 3 {
		if lock := b.Fail("k"); lock != 0 {
			t.Fatalf("free failure %d locked for %v", i+1, lock)
		}
	}
	want := []time.Duration{time.Minute, 2 * time.Minute, 4 * time.Minute, 8 * time.Minute, 8 * time.Minute}
	for i, w := range want {
		if lock := b.Fail("k"); lock != w {
			t.Fatalf("failure %d: lock %v, want %v", i+4, lock, w)
		}
	}
	if got := b.Locked("k"); got != 8*time.Minute {
		t.Fatalf("Locked = %v, want 8m", got)
	}
	if got := b.Locked("other"); got != 0 {
		t.Fatalf("other key locked for %v", got)
	}
	c.add(9 * time.Minute)
	if got := b.Locked("k"); got != 0 {
		t.Fatalf("still locked after the lock ran out: %v", got)
	}
	b.Reset("k")
	if lock := b.Fail("k"); lock != 0 {
		t.Fatalf("after Reset the first failure locked for %v", lock)
	}
}

// Several keys pay together: when one has no token left, none is charged.
func TestAllowAllChargesEveryKeyOrNone(t *testing.T) {
	c := newClock()
	b := NewBucketsPerHour(2, 2).WithClock(c.now)
	for i := range 2 {
		if ok, _ := b.AllowAll("ada", "house"); !ok {
			t.Fatalf("request %d refused", i+1)
		}
	}
	if ok, wait := b.AllowAll("bo", "house"); ok || wait != 30*time.Minute {
		t.Fatalf("bo from the full address: %v, wait %v", ok, wait)
	}
	for i := range 2 {
		if ok, _ := b.Allow("bo"); !ok {
			t.Fatalf("bo paid for a refused request (%d)", i+1)
		}
	}
}

func TestBackoffForgetsOldFailures(t *testing.T) {
	c := newClock()
	b := NewBackoff(1, time.Minute, time.Hour)
	b.now = c.now
	b.Fail("k")
	c.add(25 * time.Hour)
	if lock := b.Fail("k"); lock != 0 {
		t.Fatalf("a failure a day later counted with the old one: lock %v", lock)
	}
}
