package rt

import (
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
)

// Socket-level limits (M4.6). The room applies per-message rates; these
// stop a client before a message reaches the room.
const (
	FrameRate  = 60 // frames per second, sustained (Input 20 + Ping 1 + chat)
	FrameBurst = 60
	PingRate   = 4 // more Pings are ignored
)

// ipLimiter caps open sockets per client address.
type ipLimiter struct {
	max int
	mu  sync.Mutex
	n   map[string]int
}

func newIPLimiter(max int) *ipLimiter { return &ipLimiter{max: max, n: map[string]int{}} }

func (l *ipLimiter) acquire(ip string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.n[ip] >= l.max {
		return false
	}
	l.n[ip]++
	return true
}

func (l *ipLimiter) release(ip string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.n[ip]--; l.n[ip] <= 0 {
		delete(l.n, ip)
	}
}

// clientIP is the address the limits apply to. Behind a reverse proxy
// (trustProxy) it is the last X-Forwarded-For hop, the one the proxy added;
// earlier hops come from the client and could be forged.
func clientIP(r *http.Request, trustProxy bool) string {
	if trustProxy {
		if xff := r.Header.Values("X-Forwarded-For"); len(xff) > 0 {
			hops := strings.Split(xff[len(xff)-1], ",")
			if ip := strings.TrimSpace(hops[len(hops)-1]); ip != "" {
				return ip
			}
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

// rate is a small token bucket for one socket's reader goroutine.
type rate struct {
	tokens float64
	last   time.Time
}

func (b *rate) take(now time.Time, perSec, burst float64) bool {
	if b.last.IsZero() {
		b.tokens = burst
	} else {
		b.tokens = min(burst, b.tokens+now.Sub(b.last).Seconds()*perSec)
	}
	b.last = now
	if b.tokens < 1 {
		return false
	}
	b.tokens--
	return true
}
