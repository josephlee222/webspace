// Package clientip finds the address a request came from, for per-client
// limits (realtime sockets, crash reports).
package clientip

import (
	"net"
	"net/http"
	"strings"
)

// Of returns the client address of r. Behind a reverse proxy (trustProxy)
// it is the last X-Forwarded-For hop, the one the proxy added; earlier hops
// come from the client and could be forged.
func Of(r *http.Request, trustProxy bool) string {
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
