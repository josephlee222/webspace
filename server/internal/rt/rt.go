// Package rt is the realtime WebSocket endpoint, GET /rt with the session
// token in the subprotocol header (see TokenProtocol) or, from v0.1 apps,
// /rt?token=<JWT>.
//
// It checks the session token, waits for the client's Hello, seats the
// client in a room and then pumps frames both ways: one goroutine reads the
// socket and hands messages to the room, another writes what the room
// queues. Every frame is one FlatBuffers Envelope (package protogo).
package rt

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/coder/websocket"
	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/avatars"
	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/room"
	"github.com/josephlee222/webspace/server/internal/textclean"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// Limits and timeouts.
const (
	MaxFrame     = 4 << 10
	HelloTimeout = 10 * time.Second
	IdleTimeout  = 30 * time.Second // clients Ping at 1 Hz
	WriteTimeout = 5 * time.Second
	// KickGrace is how long the server lets an app close the socket itself
	// after a Kick. Closing at once can lose the Kick: Godot's WebSocketPeer
	// throws away frames it has not handed out yet when the close handshake
	// ends in the same poll, so the app saw only "connection lost". Apps
	// close as soon as they read a Kick.
	KickGrace      = 2 * time.Second
	MaxBuiltinName = 32
	DefaultName    = "Guest"
	closeGoingAway = websocket.StatusGoingAway
)

// Spaces finds the room settings of a served space.
type Spaces func(path string) (room.Space, bool)

// Handler serves /rt. Create it with New.
type Handler struct {
	log        *slog.Logger
	auth       *auth.Service
	rooms      *room.Manager
	spaces     Spaces
	banned     func(key string) bool
	trustProxy bool
	perIP      *ipLimiter
	shared     bool
}

// Config wires a Handler.
type Config struct {
	Log           *slog.Logger
	Auth          *auth.Service
	Rooms         *room.Manager
	Spaces        Spaces
	Banned        func(key string) bool // wsd.toml bans; nil: none
	MaxConnsPerIP int
	TrustProxy    bool // take the client address from X-Forwarded-For
	// SharedAvatars passes "sha256:<hex>" avatar refs on (this server
	// keeps shared avatars, internal/avatars); otherwise they become "".
	SharedAvatars bool
}

// New creates a Handler.
func New(c Config) *Handler {
	if c.MaxConnsPerIP < 1 {
		c.MaxConnsPerIP = 1
	}
	if c.Banned == nil {
		c.Banned = func(string) bool { return false }
	}
	return &Handler{
		log: c.Log, auth: c.Auth, rooms: c.Rooms, spaces: c.Spaces, banned: c.Banned,
		trustProxy: c.TrustProxy, perIP: newIPLimiter(c.MaxConnsPerIP), shared: c.SharedAvatars,
	}
}

// The app names the WebSocket subprotocol Subprotocol and passes its session
// token as a second one, TokenProtocol + token, so the token stays out of the
// address (and so out of proxy access logs). Apps that only know /rt?token=
// (v0.1) still work: the session answer's "room_auth" tells newer apps that
// this server takes the header.
const (
	Subprotocol   = "webspace"
	TokenProtocol = "webspace.token."
)

// tokenOf finds the session token: in the subprotocol header, else the query.
func tokenOf(r *http.Request) string {
	for _, v := range r.Header.Values("Sec-WebSocket-Protocol") {
		for _, p := range strings.Split(v, ",") {
			if t, ok := strings.CutPrefix(strings.TrimSpace(p), TokenProtocol); ok {
				return t
			}
		}
	}
	return r.URL.Query().Get("token")
}

func (h *Handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	claims, err := h.auth.Verify(tokenOf(r))
	if err != nil || claims.Host != r.Host {
		http.Error(w, "invalid or expired session token", http.StatusUnauthorized)
		return
	}
	ip := clientIP(r, h.trustProxy)
	if h.banned(claims.Key) || h.rooms.Banned(claims.Key) || h.rooms.BannedAddr(ip) {
		http.Error(w, "banned", http.StatusForbidden)
		return
	}
	sp, ok := h.spaces(claims.Space)
	if !ok {
		http.Error(w, "space not found", http.StatusNotFound)
		return
	}
	if !h.perIP.acquire(ip) {
		w.Header().Set("Retry-After", "10")
		http.Error(w, "too many connections from this address", http.StatusTooManyRequests)
		return
	}
	defer h.perIP.release(ip)
	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		// The token in the URL is the only credential (no cookies), so a
		// page on another origin gains nothing by opening this socket; the
		// web client needs cross-origin access.
		InsecureSkipVerify: true,
		// Snapshots are small binary frames; deflate costs CPU per client
		// per tick for little gain.
		CompressionMode: websocket.CompressionDisabled,
		// Chosen when the app offers it (it then also offers its token);
		// never the token itself.
		Subprotocols: []string{Subprotocol},
	})
	if err != nil {
		return // Accept already answered
	}
	conn.SetReadLimit(MaxFrame)
	h.serve(r.Context(), conn, claims, sp, ip)
}

func (h *Handler) serve(ctx context.Context, conn *websocket.Conn, claims auth.Claims, sp room.Space, ip string) {
	defer conn.CloseNow()
	b := flatbuffers.NewBuilder(256)

	hello, err := readHello(ctx, conn)
	if err != nil {
		var kick kickError
		if errors.As(err, &kick) {
			if writeNow(ctx, conn, protogo.EncodeKick(b, kick.reason, kick.msg)) == nil {
				awaitClose(ctx, conn)
			}
			conn.Close(websocket.StatusPolicyViolation, kick.msg)
		}
		return
	}
	c := room.NewClient(claims.Key, cleanName(hello.Name), cleanAvatarRef(hello.AvatarURL, h.shared), 0)
	c.Protocol = protocolOf(hello)
	c.Addr = ip
	c.Version = hello.ClientVersion
	rm, err := h.rooms.Join(sp, c)
	if err != nil {
		reason := wsproto.KickReasonServerShutdown
		if errors.Is(err, room.ErrBanned) {
			reason = wsproto.KickReasonBanned
		}
		if writeNow(ctx, conn, protogo.EncodeKick(b, reason, err.Error())) == nil {
			awaitClose(ctx, conn)
		}
		conn.Close(websocket.StatusPolicyViolation, "not admitted")
		return
	}
	defer rm.Leave(c)

	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	go h.write(ctx, conn, c)
	go measurePing(ctx, conn, c)

	var frames, pings rate
	for {
		rctx, rcancel := context.WithTimeout(ctx, IdleTimeout)
		typ, data, err := conn.Read(rctx)
		rcancel()
		if err != nil {
			return
		}
		now := time.Now()
		if !frames.take(now, FrameRate, FrameBurst) {
			if writeNow(ctx, conn, protogo.EncodeKick(b, wsproto.KickReasonRateLimited, "too many messages")) == nil {
				awaitClose(ctx, conn)
			}
			conn.Close(websocket.StatusPolicyViolation, "rate limited")
			return
		}
		if typ != websocket.MessageBinary || c.Finished() {
			continue // a dropped client's last frames go nowhere
		}
		env, err := protogo.Decode(data)
		if err != nil {
			continue
		}
		switch env.MessageType() {
		case wsproto.MessagePing:
			if !pings.take(now, PingRate, PingRate) {
				continue
			}
			if t, ok := protogo.ReadPing(env); ok {
				c.Send(append([]byte(nil), protogo.EncodePong(b, t, uint64(time.Now().UnixMicro()))...))
			}
		case wsproto.MessageInput:
			if in, ok := protogo.ReadInput(env); ok {
				rm.Input(c, in)
			}
		case wsproto.MessageChat:
			if _, text, ok := protogo.ReadChat(env); ok {
				rm.Chat(c, text)
			}
		case wsproto.MessageEmote:
			if _, id, ok := protogo.ReadEmote(env); ok {
				rm.Emote(c, id)
			}
		case wsproto.MessageLogicInput:
			if in, ok := protogo.ReadLogicInput(env); ok && c.Protocol >= room.LogicProtocol {
				rm.Logic(c, in)
			}
		}
	}
}

// write copies the client's queue to the socket until the room drops the
// client or the reader stops.
// PingEvery is how often the admin page's ping column is refreshed: a
// WebSocket ping (a control frame every app answers by itself, so no
// protocol change) timed to its pong.
const PingEvery = 10 * time.Second

func measurePing(ctx context.Context, conn *websocket.Conn, c *room.Client) {
	t := time.NewTicker(PingEvery)
	defer t.Stop()
	for {
		pctx, cancel := context.WithTimeout(ctx, PingEvery)
		start := time.Now()
		err := conn.Ping(pctx)
		cancel()
		if err != nil {
			if ctx.Err() != nil {
				return
			}
		} else {
			c.SetPing(time.Since(start))
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

func (h *Handler) write(ctx context.Context, conn *websocket.Conn, c *room.Client) {
	for {
		select {
		case f := <-c.Out():
			if writeNow(ctx, conn, f) != nil {
				conn.CloseNow()
				return
			}
		case <-c.Done():
			// Flush what the room queued last (Kick), give the app
			// KickGrace to read it and close (the reader then returns and
			// cancels ctx), then close.
			for {
				select {
				case f := <-c.Out():
					if writeNow(ctx, conn, f) != nil {
						conn.CloseNow()
						return
					}
					continue
				default:
				}
				break
			}
			grace := time.NewTimer(KickGrace)
			select {
			case <-ctx.Done():
			case <-grace.C:
			}
			grace.Stop()
			conn.Close(websocket.StatusNormalClosure, "")
			return
		case <-ctx.Done():
			return
		}
	}
}

// awaitClose reads (and drops) frames until the app closes the socket or
// KickGrace passes, so a Kick just written reaches the app before the
// server closes. Only for the goroutine that reads conn.
func awaitClose(ctx context.Context, conn *websocket.Conn) {
	gctx, cancel := context.WithTimeout(ctx, KickGrace)
	defer cancel()
	for {
		if _, _, err := conn.Read(gctx); err != nil {
			return
		}
	}
}

func writeNow(ctx context.Context, conn *websocket.Conn, frame []byte) error {
	wctx, cancel := context.WithTimeout(ctx, WriteTimeout)
	defer cancel()
	return conn.Write(wctx, websocket.MessageBinary, frame)
}

type kickError struct {
	reason wsproto.KickReason
	msg    string
}

func (k kickError) Error() string { return k.msg }

func readHello(ctx context.Context, conn *websocket.Conn) (protogo.Hello, error) {
	hctx, cancel := context.WithTimeout(ctx, HelloTimeout)
	defer cancel()
	for {
		typ, data, err := conn.Read(hctx)
		if err != nil {
			return protogo.Hello{}, err
		}
		if typ != websocket.MessageBinary {
			continue
		}
		env, err := protogo.Decode(data)
		if err != nil {
			continue
		}
		// Versions 3 and 4 only append to version 2, so all are welcome; a
		// newer client names its own version in Hello.protocol.
		if v := env.Version(); v < wsproto.ProtocolVersionV2 || v > wsproto.ProtocolVersionCurrent {
			return protogo.Hello{}, kickError{wsproto.KickReasonProtocolMismatch, "protocol version not supported; update the client"}
		}
		if h, ok := protogo.ReadHello(env); ok {
			return h, nil
		}
		// Ping before Hello is fine; anything else waits for the Hello.
	}
}

// protocolOf is the version the server uses with a client: the newer of
// its Hello envelope's version and Hello.protocol, at most our own.
func protocolOf(h protogo.Hello) uint16 {
	v := max(uint16(h.Version), h.Protocol)
	return min(v, uint16(wsproto.ProtocolVersionCurrent))
}

// cleanName keeps a display name printable and short.
func cleanName(n string) string {
	n = strings.Map(func(r rune) rune {
		if !unicode.IsPrint(r) {
			return -1
		}
		return r
	}, textclean.Clean(n, false))
	n = strings.TrimSpace(n)
	if utf8.RuneCountInString(n) > contract.MaxNameLen {
		n = string([]rune(n)[:contract.MaxNameLen])
	}
	if n == "" {
		return DefaultName
	}
	return n
}

// cleanAvatarRef keeps the avatar refs clients can show; anything else
// means "default avatar":
//
//	builtin:<name>   one of the app's own avatars (lowercase letters, digits, _ and -)
//	sha256:<hex>     an avatar shared through this server's /api/avatars
//	                 (only when shared avatars are on)
func cleanAvatarRef(s string, shared bool) string {
	if name, ok := strings.CutPrefix(s, "builtin:"); ok {
		if name == "" || len(name) > MaxBuiltinName {
			return ""
		}
		for _, c := range name {
			if (c < 'a' || c > 'z') && (c < '0' || c > '9') && c != '_' && c != '-' {
				return ""
			}
		}
		return s
	}
	if id, ok := strings.CutPrefix(s, avatars.Ref); ok && shared && avatars.ValidID(id) {
		return s
	}
	return ""
}
