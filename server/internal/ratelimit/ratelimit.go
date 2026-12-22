// Package ratelimit holds the per-client limits wsd applies before a client
// reaches a room: a token bucket per key (a client address, an identity key)
// and a growing lock-out after repeated failures (wrong passwords).
//
// Both keep memory bounded: past MaxKeys entries they drop the ones that no
// longer limit anything, and if that is not enough, everything (clients then
// start from a clean slate, which only ever loosens a limit).
package ratelimit

import (
	"sync"
	"time"
)

// MaxKeys bounds the entries each limiter keeps.
const MaxKeys = 65536

// Buckets is a token bucket per key: Burst requests at once, then PerMinute
// a minute. Safe for concurrent use.
type Buckets struct {
	perSec float64
	burst  float64
	now    func() time.Time

	mu sync.Mutex
	m  map[string]*bucket
}

type bucket struct {
	tokens float64
	last   time.Time
}

// NewBuckets makes a limiter allowing burst requests at once and perMinute a
// minute after that, per key.
func NewBuckets(perMinute, burst int) *Buckets {
	return &Buckets{perSec: float64(perMinute) / 60, burst: float64(max(burst, 1)), now: time.Now, m: map[string]*bucket{}}
}

// NewBucketsPerHour is NewBuckets for slow limits: burst at once, then
// perHour an hour.
func NewBucketsPerHour(perHour, burst int) *Buckets {
	return &Buckets{perSec: float64(perHour) / 3600, burst: float64(max(burst, 1)), now: time.Now, m: map[string]*bucket{}}
}

// WithClock makes b read the time from now (a test's clock).
func (b *Buckets) WithClock(now func() time.Time) *Buckets {
	b.now = now
	return b
}

// Allow takes one token for key. When none is left it returns false and
// how long until the next one.
func (b *Buckets) Allow(key string) (bool, time.Duration) { return b.AllowAll(key) }

// AllowAll takes one token for each of keys (a person and their address),
// or none when one of them has none left: then it returns false and how
// long until every key has one.
func (b *Buckets) AllowAll(keys ...string) (bool, time.Duration) {
	now := b.now()
	b.mu.Lock()
	defer b.mu.Unlock()
	var wait time.Duration
	for _, key := range keys {
		wait = max(wait, b.waitLocked(key, now))
	}
	if wait > 0 {
		return false, wait
	}
	for _, key := range keys {
		if k := b.m[key]; k != nil {
			k.tokens--
		}
	}
	return true, 0
}

// waitLocked refills key's bucket and returns how long until it has a token
// (0: now).
func (b *Buckets) waitLocked(key string, now time.Time) time.Duration {
	k, ok := b.m[key]
	if !ok {
		if len(b.m) >= MaxKeys {
			b.pruneLocked(now)
		}
		k = &bucket{tokens: b.burst, last: now}
		b.m[key] = k
	}
	k.tokens = min(b.burst, k.tokens+now.Sub(k.last).Seconds()*b.perSec)
	k.last = now
	if k.tokens < 1 {
		if b.perSec <= 0 {
			return time.Hour
		}
		return max(1, time.Duration((1-k.tokens)/b.perSec*float64(time.Second)))
	}
	return 0
}

// pruneLocked drops buckets that have refilled (they limit nothing).
func (b *Buckets) pruneLocked(now time.Time) {
	for key, k := range b.m {
		if k.tokens+now.Sub(k.last).Seconds()*b.perSec >= b.burst {
			delete(b.m, key)
		}
	}
	if len(b.m) >= MaxKeys {
		clear(b.m)
	}
}

// Backoff locks a key out after repeated failures: Free failures cost
// nothing, then each one locks the key for Base, doubling up to Max. A key
// with no failure for Forget starts over. Safe for concurrent use.
type Backoff struct {
	Free   int
	Base   time.Duration
	Max    time.Duration
	Forget time.Duration
	now    func() time.Time

	mu sync.Mutex
	m  map[string]*strikes
}

type strikes struct {
	n     int
	until time.Time // locked until
	last  time.Time // last failure
}

// NewBackoff makes a lock-out: free failures, then base doubling up to max.
// Entries are forgotten a day after their last failure.
func NewBackoff(free int, base, maxLock time.Duration) *Backoff {
	return &Backoff{Free: free, Base: base, Max: maxLock, Forget: 24 * time.Hour, now: time.Now, m: map[string]*strikes{}}
}

// Locked returns how long key is still locked out (0: not locked).
func (b *Backoff) Locked(key string) time.Duration {
	now := b.now()
	b.mu.Lock()
	defer b.mu.Unlock()
	if s, ok := b.m[key]; ok && now.Before(s.until) {
		return s.until.Sub(now)
	}
	return 0
}

// Fail counts a failure for key and returns the lock it now has (0: none).
func (b *Backoff) Fail(key string) time.Duration {
	now := b.now()
	b.mu.Lock()
	defer b.mu.Unlock()
	s, ok := b.m[key]
	if ok && now.Sub(s.last) > b.Forget {
		s.n = 0
	}
	if !ok {
		if len(b.m) >= MaxKeys {
			b.pruneLocked(now)
		}
		s = &strikes{}
		b.m[key] = s
	}
	s.n++
	s.last = now
	if s.n <= b.Free {
		return 0
	}
	lock := b.Base
	for i := s.n - b.Free - 1; i > 0 && lock < b.Max; i-- {
		lock *= 2
	}
	lock = min(lock, b.Max)
	s.until = now.Add(lock)
	return lock
}

// Reset forgets key's failures (after a success).
func (b *Backoff) Reset(key string) {
	b.mu.Lock()
	delete(b.m, key)
	b.mu.Unlock()
}

func (b *Backoff) pruneLocked(now time.Time) {
	for key, s := range b.m {
		if now.After(s.until) && now.Sub(s.last) > b.Forget {
			delete(b.m, key)
		}
	}
	if len(b.m) >= MaxKeys {
		clear(b.m)
	}
}
