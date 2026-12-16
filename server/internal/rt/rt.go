// Package rt is the realtime WebSocket endpoint, GET /rt?token=<JWT>.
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
	"net/url"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/coder/websocket"
	flatbuffers "github.com/google/flatbuffers/go"

	protogo "github.com/josephlee222/webspace/proto/go"
	"github.com/josephlee222/webspace/proto/go/wsproto"
	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/room"
)

// Limits and timeouts.
const (
	MaxFrame       = 4 << 10
	HelloTimeout   = 10 * time.Second
	IdleTimeout    = 30 * time.Second // clients Ping at 1 Hz
	WriteTimeout   = 5 * time.Second
	MaxNameRunes   = 32
	MaxAvatarURL   = 512
	DefaultName    = "Guest"
	closeGoingAway = websocket.StatusGoingAway
)

// Spaces finds the room settings of a served space.
type Spaces func(path string) (room.Space, bool)

// Handler serves /rt.
type Handler struct {
	Log    *slog.Logger
	Auth   *auth.Service
	Rooms  *room.Manager
	Spaces Spaces
}

func (h *Handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	claims, err := h.Auth.Verify(r.URL.Query().Get("token"))
	if err != nil || claims.Host != r.Host {
		http.Error(w, "invalid or expired session token", http.StatusUnauthorized)
		return
	}
	sp, ok := h.Spaces(claims.Space)
	if !ok {
		http.Error(w, "space not found", http.StatusNotFound)
		return
	}
	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		// The token in the URL is the only credential (no cookies), so a
		// page on another origin gains nothing by opening this socket; the
		// web client needs cross-origin access.
		InsecureSkipVerify: true,
		// Snapshots are small binary frames; deflate costs CPU per client
		// per tick for little gain.
		CompressionMode: websocket.CompressionDisabled,
	})
	if err != nil {
		return // Accept already answered
	}
	conn.SetReadLimit(MaxFrame)
	h.serve(r.Context(), conn, claims, sp)
}

func (h *Handler) serve(ctx context.Context, conn *websocket.Conn, claims auth.Claims, sp room.Space) {
	defer conn.CloseNow()
	b := flatbuffers.NewBuilder(256)

	hello, err := readHello(ctx, conn)
	if err != nil {
		var kick kickError
		if errors.As(err, &kick) {
			writeNow(ctx, conn, protogo.EncodeKick(b, kick.reason, kick.msg))
			conn.Close(websocket.StatusPolicyViolation, kick.msg)
		}
		return
	}
	c := room.NewClient(claims.Key, cleanName(hello.Name), cleanAvatarURL(hello.AvatarURL), 0)
	rm, err := h.Rooms.Join(sp, c)
	if err != nil {
		writeNow(ctx, conn, protogo.EncodeKick(b, wsproto.KickReasonServerShutdown, err.Error()))
		conn.Close(closeGoingAway, "server is shutting down")
		return
	}
	defer rm.Leave(c)

	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	go h.write(ctx, conn, c)

	for {
		rctx, rcancel := context.WithTimeout(ctx, IdleTimeout)
		typ, data, err := conn.Read(rctx)
		rcancel()
		if err != nil {
			return
		}
		if typ != websocket.MessageBinary {
			continue
		}
		env, err := protogo.Decode(data)
		if err != nil {
			continue
		}
		switch env.MessageType() {
		case wsproto.MessagePing:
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
		}
	}
}

// write copies the client's queue to the socket until the room drops the
// client or the reader stops.
func (h *Handler) write(ctx context.Context, conn *websocket.Conn, c *room.Client) {
	for {
		select {
		case f := <-c.Out():
			if writeNow(ctx, conn, f) != nil {
				conn.CloseNow()
				return
			}
		case <-c.Done():
			// Flush what the room queued last (Kick), then close.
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
			conn.Close(websocket.StatusNormalClosure, "")
			return
		case <-ctx.Done():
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
		if env.Version() != wsproto.ProtocolVersionCurrent {
			return protogo.Hello{}, kickError{wsproto.KickReasonProtocolMismatch, "protocol version not supported; update the client"}
		}
		if h, ok := protogo.ReadHello(env); ok {
			return h, nil
		}
		// Ping before Hello is fine; anything else waits for the Hello.
	}
}

// cleanName keeps a display name printable and short.
func cleanName(n string) string {
	n = strings.Map(func(r rune) rune {
		if !unicode.IsPrint(r) {
			return -1
		}
		return r
	}, strings.ToValidUTF8(n, ""))
	n = strings.TrimSpace(n)
	if utf8.RuneCountInString(n) > MaxNameRunes {
		n = string([]rune(n)[:MaxNameRunes])
	}
	if n == "" {
		return DefaultName
	}
	return n
}

// cleanAvatarURL keeps only short absolute http(s) URLs; anything else means
// "default avatar".
func cleanAvatarURL(s string) string {
	if s == "" || len(s) > MaxAvatarURL {
		return ""
	}
	u, err := url.Parse(s)
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Host == "" {
		return ""
	}
	return s
}
