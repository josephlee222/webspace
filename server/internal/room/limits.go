package room

import (
	"math"
	"time"

	protogo "github.com/josephlee222/webspace/server/proto"
)

// Message rates per client. Bursts let a client catch up after a network stall
// without being punished.
const (
	InputRate, InputBurst = 30, 15 // Inputs per second; extra Inputs are dropped, without a strike
	ChatRate, ChatBurst   = 2, 3   // chat lines per second
	EmoteRate, EmoteBurst = 2, 3
	// Each refused chat line, emote or press is a strike; strikes drain at 1/s and a
	// client over MaxStrikes is kicked with KickReason.RateLimited.
	MaxStrikes = 20
)

// Movement checks. Movement is client-authoritative, so the server only
// refuses moves no honest client makes: faster than MaxSpeed (with 25 % slack
// for timing jitter), falling faster than FallSpeed, or teleports more often
// than TeleportCooldown.
const (
	SpeedSlack       = 1.25
	BudgetSeconds    = 2.0  // how much unused movement a client may bank
	FallSpeed        = 60.0 // m/s
	TeleportCooldown = 3 * time.Second
	// FlagTeleport (AvatarState.flags bit 1) marks an intentional jump in
	// position: a same-space portal or a respawn.
	FlagTeleport = 1 << 1
)

// bucket is a token bucket: rate tokens per second up to burst.
type bucket struct {
	tokens float64
	last   time.Time
}

func (b *bucket) take(now time.Time, rate, burst float64) bool {
	b.fill(now, rate, burst)
	if b.tokens < 1 {
		return false
	}
	b.tokens--
	return true
}

func (b *bucket) fill(now time.Time, rate, burst float64) {
	if b.last.IsZero() { // first use: a full bucket
		b.tokens = burst
	} else {
		b.tokens = math.Min(burst, b.tokens+now.Sub(b.last).Seconds()*rate)
	}
	b.last = now
}

// mover checks one client's successive positions.
type mover struct {
	walk, fall   bucket // metres the client may still cover
	lastTeleport time.Time
}

// start begins checking from a first position, with nothing banked.
func (m *mover) start(now time.Time) {
	m.walk = bucket{last: now}
	m.fall = bucket{last: now}
}

// allow reports whether moving from a to b (metres) now is plausible, and
// spends the distance if so.
func (m *mover) allow(now time.Time, a, b [3]float64, teleport bool, maxSpeed float64) bool {
	walkRate := maxSpeed * SpeedSlack
	m.walk.fill(now, walkRate, walkRate*BudgetSeconds)
	m.fall.fill(now, FallSpeed, FallSpeed*BudgetSeconds)
	if teleport {
		if !m.lastTeleport.IsZero() && now.Sub(m.lastTeleport) < TeleportCooldown {
			return false
		}
		m.lastTeleport = now
		return true
	}
	dx, dy, dz := b[0]-a[0], b[1]-a[1], b[2]-a[2]
	walk := math.Hypot(dx, dz)
	fall := 0.0
	if dy > 0 {
		walk = math.Sqrt(walk*walk + dy*dy) // climbing and jumping count as walking
	} else {
		fall = -dy
	}
	const eps = 1e-3 // quantisation noise
	if walk > m.walk.tokens+eps || fall > m.fall.tokens+eps {
		return false
	}
	m.walk.tokens = math.Max(0, m.walk.tokens-walk)
	m.fall.tokens = math.Max(0, m.fall.tokens-fall)
	return true
}

// metres converts a quantised position to metres in b.
func metres(p [3]uint16, b protogo.Bounds) [3]float64 { return protogo.DequantizePos(p, b) }
