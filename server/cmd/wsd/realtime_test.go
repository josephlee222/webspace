package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/server/internal/auth"
	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/rt"
	"github.com/josephlee222/webspace/server/internal/site"
	"github.com/josephlee222/webspace/server/internal/testspace"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

func startServer(t *testing.T) *httptest.Server {
	t.Helper()
	return startServerWith(t, handlerOptions{Realtime: config.Realtime{MaxConnsPerIP: 3}})
}

func startServerWith(t *testing.T, o handlerOptions) *httptest.Server {
	t.Helper()
	return startServerFiles(t, o, nil)
}

// startServerFiles serves the test plaza with files written over it (paths
// relative to the data folder).
func startServerFiles(t *testing.T, o handlerOptions, files map[string]string) *httptest.Server {
	t.Helper()
	dir := t.TempDir()
	testspace.Space(t, dir, "plaza", "Plaza")
	testspace.Write(t, dir, files)
	log := slog.New(slog.DiscardHandler)
	h, err := site.New(log, "", dir)
	if err != nil {
		t.Fatal(err)
	}
	handler, rooms, err := newHandler(log, h, o)
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(handler)
	t.Cleanup(func() { rooms.Close(); srv.Close() })
	return srv
}

func postJSON(t *testing.T, u string, body any) map[string]any {
	t.Helper()
	raw, _ := json.Marshal(body)
	resp, err := http.Post(u, "application/json", bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var out map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&out)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("POST %s: %d %v", u, resp.StatusCode, out)
	}
	return out
}

type rtClient struct {
	t    *testing.T
	conn *websocket.Conn
	b    *flatbuffers.Builder
}

// connect runs the whole join flow of the spec: challenge, signed verify,
// socket with the token, Hello.
func connect(t *testing.T, srv *httptest.Server, name string) (*rtClient, protogo.Welcome) {
	t.Helper()
	c, w, _ := connectWith(t, srv, protogo.Hello{Name: name, ClientVersion: "test"}, nil)
	return c, w
}

// connectWith joins with hello; beforeHello (optional) runs with the
// session answer before the socket opens.
func connectWith(t *testing.T, srv *httptest.Server, hello protogo.Hello, beforeHello func(session map[string]any)) (*rtClient, protogo.Welcome, map[string]any) {
	t.Helper()
	c, v := sendHello(t, srv, hello, beforeHello)
	w, ok := protogo.ReadWelcome(c.next(wsproto.MessageWelcome))
	if !ok {
		t.Fatal("bad welcome")
	}
	return c, w, v
}

// sendHello opens the socket and sends hello without waiting for the
// answer (a Welcome, or a Kick for an app the space turns away).
func sendHello(t *testing.T, srv *httptest.Server, hello protogo.Hello, beforeHello func(session map[string]any)) (*rtClient, map[string]any) {
	t.Helper()
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	key := base64.RawURLEncoding.EncodeToString(pub)
	ch := postJSON(t, srv.URL+"/api/session", map[string]string{"space": "/plaza", "key": key})
	host := strings.TrimPrefix(srv.URL, "http://")
	sig := ed25519.Sign(priv, auth.SignedMessage(host, "/plaza", ch["nonce"].(string)))
	v := postJSON(t, srv.URL+"/api/session/verify", map[string]string{
		"nonce": ch["nonce"].(string), "signature": base64.RawURLEncoding.EncodeToString(sig),
	})
	room := v["room"].(string)
	if room != "ws://"+host+"/rt" {
		t.Fatalf("room %q", room)
	}
	if beforeHello != nil {
		beforeHello(v)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	// As the app does when the session answer says room_auth "subprotocol":
	// the token travels in the header, not the address.
	if v["room_auth"] != "subprotocol" {
		t.Fatalf("room_auth %v", v["room_auth"])
	}
	conn, _, err := websocket.Dial(ctx, room, &websocket.DialOptions{
		Subprotocols: []string{rt.Subprotocol, rt.TokenProtocol + v["token"].(string)},
	})
	if err != nil {
		t.Fatal(err)
	}
	if conn.Subprotocol() != rt.Subprotocol {
		t.Fatalf("server chose subprotocol %q, want %q", conn.Subprotocol(), rt.Subprotocol)
	}
	t.Cleanup(func() { conn.CloseNow() })
	c := &rtClient{t: t, conn: conn, b: flatbuffers.NewBuilder(256)}
	c.send(protogo.EncodeHello(c.b, hello))
	return c, v
}

func (c *rtClient) send(frame []byte) {
	c.t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	if err := c.conn.Write(ctx, websocket.MessageBinary, frame); err != nil {
		c.t.Fatal(err)
	}
}

func (c *rtClient) next(want wsproto.Message) *wsproto.Envelope {
	c.t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	for {
		_, data, err := c.conn.Read(ctx)
		if err != nil {
			c.t.Fatalf("waiting for %s: %v", wsproto.EnumNamesMessage[want], err)
		}
		env, err := protogo.Decode(data)
		if err != nil {
			c.t.Fatal(err)
		}
		if env.MessageType() == want {
			return env
		}
	}
}

func TestRealtimeJoinMoveChat(t *testing.T) {
	srv := startServer(t)

	// The manifest advertises the session API.
	req, _ := http.NewRequest(http.MethodGet, srv.URL+"/plaza", nil)
	req.Header.Set("Accept", "application/webspace+json")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&m)
	resp.Body.Close()
	if rtm, _ := m["realtime"].(map[string]any); rtm["session"] != "/api/session" {
		t.Fatalf("manifest realtime %v", m["realtime"])
	}

	a, wa := connect(t, srv, "Ada")
	if wa.Instance != 1 || wa.TickRate != 20 || wa.Bounds.Max[0] != 256 {
		t.Fatalf("welcome %+v", wa)
	}
	b, wb := connect(t, srv, "Bo\x00b")
	if u, _ := protogo.ReadJoin(a.next(wsproto.MessageJoin)); u.ID != wb.YourID || u.Name != "Bob" {
		t.Fatalf("join %+v", u)
	}

	pos := protogo.QuantizePos([3]float64{1, 2, 3}, wa.Bounds)
	b.send(protogo.EncodeInput(b.b, protogo.Input{Seq: 1, State: protogo.Avatar{Pos: pos}}))
	for {
		s, _ := protogo.ReadSnapshot(a.next(wsproto.MessageSnapshot))
		if len(s.Avatars) == 1 && s.Avatars[0].Pos == pos && s.Avatars[0].ID == wb.YourID {
			break
		}
	}

	b.send(protogo.EncodePing(b.b, 42))
	if c, _, ok := protogo.ReadPong(b.next(wsproto.MessagePong)); !ok || c != 42 {
		t.Fatalf("pong %d", c)
	}

	a.send(protogo.EncodeChat(a.b, 0, "hi Bo"))
	if from, text, _ := protogo.ReadChat(b.next(wsproto.MessageChat)); from != wa.YourID || text != "hi Bo" {
		t.Fatalf("chat %d %q", from, text)
	}

	b.conn.Close(websocket.StatusNormalClosure, "")
	if id, _ := protogo.ReadLeave(a.next(wsproto.MessageLeave)); id != wb.YourID {
		t.Fatalf("leave %d", id)
	}
}

func TestRealtimeRejectsBadTokens(t *testing.T) {
	srv := startServer(t)
	for _, tok := range []string{"", "nope"} {
		resp, err := http.Get(srv.URL + "/rt?token=" + tok)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != http.StatusUnauthorized {
			t.Errorf("token %q: %d", tok, resp.StatusCode)
		}
	}
}

func TestRealtimeOldProtocolIsKicked(t *testing.T) {
	srv := startServer(t)
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	key := base64.RawURLEncoding.EncodeToString(pub)
	ch := postJSON(t, srv.URL+"/api/session", map[string]string{"space": "/plaza", "key": key})
	host := strings.TrimPrefix(srv.URL, "http://")
	sig := ed25519.Sign(priv, auth.SignedMessage(host, "/plaza", ch["nonce"].(string)))
	v := postJSON(t, srv.URL+"/api/session/verify", map[string]string{
		"nonce": ch["nonce"].(string), "signature": base64.RawURLEncoding.EncodeToString(sig),
	})
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	conn, _, err := websocket.Dial(ctx, v["room"].(string)+"?token="+url.QueryEscape(v["token"].(string)), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.CloseNow()
	// A v1 (M0) envelope: version field V1.
	b := flatbuffers.NewBuilder(64)
	wsproto.PingStart(b)
	ping := wsproto.PingEnd(b)
	wsproto.EnvelopeStart(b)
	wsproto.EnvelopeAddVersion(b, wsproto.ProtocolVersionV1)
	wsproto.EnvelopeAddMessageType(b, wsproto.MessagePing)
	wsproto.EnvelopeAddMessage(b, ping)
	b.FinishWithFileIdentifier(wsproto.EnvelopeEnd(b), []byte(protogo.FileIdentifier))
	if err := conn.Write(ctx, websocket.MessageBinary, b.FinishedBytes()); err != nil {
		t.Fatal(err)
	}
	_, data, err := conn.Read(ctx)
	if err != nil {
		t.Fatal(err)
	}
	env, _ := protogo.Decode(data)
	if r, _, ok := protogo.ReadKick(env); !ok || r != wsproto.KickReasonProtocolMismatch {
		t.Fatalf("kick %v", r)
	}
}

// token runs the challenge for a fresh key and returns the room URL with token.
func token(t *testing.T, srv *httptest.Server) string {
	t.Helper()
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	key := base64.RawURLEncoding.EncodeToString(pub)
	ch := postJSON(t, srv.URL+"/api/session", map[string]string{"space": "/plaza", "key": key})
	host := strings.TrimPrefix(srv.URL, "http://")
	sig := ed25519.Sign(priv, auth.SignedMessage(host, "/plaza", ch["nonce"].(string)))
	v := postJSON(t, srv.URL+"/api/session/verify", map[string]string{
		"nonce": ch["nonce"].(string), "signature": base64.RawURLEncoding.EncodeToString(sig),
	})
	return v["room"].(string) + "?token=" + url.QueryEscape(v["token"].(string))
}

func TestRealtimeConnectionsPerIPAreCapped(t *testing.T) {
	srv := startServer(t) // max_conns_per_ip = 3
	for i := range 3 {
		connect(t, srv, fmt.Sprint("u", i))
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_, resp, err := websocket.Dial(ctx, token(t, srv), nil)
	if err == nil || resp == nil || resp.StatusCode != http.StatusTooManyRequests {
		t.Fatalf("4th connection: err %v resp %v", err, resp)
	}
}

// v0.1 apps pass the token in the address and name no subprotocol.
func TestRealtimeTokenInAddressStillWorks(t *testing.T) {
	srv := startServer(t)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	conn, _, err := websocket.Dial(ctx, token(t, srv), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.CloseNow()
	if conn.Subprotocol() != "" {
		t.Fatalf("subprotocol %q chosen for an app that named none", conn.Subprotocol())
	}
	c := &rtClient{t: t, conn: conn, b: flatbuffers.NewBuilder(256)}
	c.send(protogo.EncodeHello(c.b, protogo.Hello{Name: "old", ClientVersion: "test", Protocol: 2}))
	if _, ok := protogo.ReadWelcome(c.next(wsproto.MessageWelcome)); !ok {
		t.Fatal("no welcome")
	}
}

// A bad token in the header is refused like one in the address.
func TestRealtimeRejectsBadHeaderToken(t *testing.T) {
	srv := startServer(t)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_, resp, err := websocket.Dial(ctx, strings.Replace(srv.URL, "http", "ws", 1)+"/rt", &websocket.DialOptions{
		Subprotocols: []string{rt.Subprotocol, rt.TokenProtocol + "not.a.token"},
	})
	if err == nil || resp == nil || resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("bad header token: err %v resp %v", err, resp)
	}
}

func TestRealtimeFloodIsKicked(t *testing.T) {
	srv := startServer(t)
	c, _ := connect(t, srv, "flood")
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	frame := protogo.EncodeEmote(c.b, 0, 1)
	go func() {
		for range 500 {
			if c.conn.Write(ctx, websocket.MessageBinary, frame) != nil {
				return
			}
		}
	}()
	if r, _, ok := protogo.ReadKick(c.next(wsproto.MessageKick)); !ok || r != wsproto.KickReasonRateLimited {
		t.Fatalf("kick %v", r)
	}
}
