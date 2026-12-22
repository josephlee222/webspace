package main

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/josephlee222/webspace/server/internal/config"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// TestRealtimeLogic runs the engine's demo through a real socket: a v3 app
// gets the space's state after its Welcome and sees its press land, and a
// v2 app (no Hello.protocol) is told v2 and gets no logic.
func TestRealtimeLogic(t *testing.T) {
	demo := filepath.Join("..", "..", "internal", "logic", "testdata", "demo")
	read := func(p string) string {
		b, err := os.ReadFile(filepath.Join(demo, filepath.FromSlash(p)))
		if err != nil {
			t.Fatal(err)
		}
		return string(b)
	}
	srv := startServerFiles(t, handlerOptions{Realtime: config.Realtime{MaxConnsPerIP: 3}}, map[string]string{
		"plaza/space.json":       `{"format":"webspace/1","title":"Plaza","scene":{"url":"scene.glb"},"logic":"logic.json"}`,
		"plaza/logic.json":       read("logic.json"),
		"plaza/logic/rules.json": read("logic/rules.json"),
	})

	old, wOld := connect(t, srv, "Old")
	if wOld.Protocol != 2 {
		t.Fatalf("v2 app told protocol %d", wOld.Protocol)
	}
	c, w, _ := connectWith(t, srv, protogo.Hello{Name: "Ada", ClientVersion: "test", Protocol: 3}, nil)
	if w.Protocol != 3 {
		t.Fatalf("welcome protocol %d", w.Protocol)
	}
	st, ok := protogo.ReadLogicState(c.next(wsproto.MessageLogicState))
	if !ok || !st.Full || len(st.Machines) != 1 || st.Machines[0].State != "idle" {
		t.Fatalf("full state %+v", st)
	}

	// Stand by the button and press it.
	pos := protogo.QuantizePos([3]float64{3, 1, 0}, w.Bounds)
	c.send(protogo.EncodeInput(c.b, protogo.Input{Seq: 1, State: protogo.Avatar{Pos: pos}}))
	c.send(protogo.EncodeLogicInput(c.b, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "button"}))
	for {
		st, _ := protogo.ReadLogicState(c.next(wsproto.MessageLogicState))
		if len(st.Lights) == 1 {
			if !st.Lights[0].On {
				t.Fatalf("lights %+v", st.Lights)
			}
			break
		}
	}
	// The old app saw Ada join and the lamps' snapshot ticks go by, and
	// never a logic message.
	ctx, cancel := context.WithTimeout(context.Background(), 300*time.Millisecond)
	defer cancel()
	for {
		_, data, err := old.conn.Read(ctx)
		if err != nil {
			break // quiet for long enough
		}
		env, err := protogo.Decode(data)
		if err != nil {
			t.Fatal(err)
		}
		switch env.MessageType() {
		case wsproto.MessageLogicState, wsproto.MessageLogicEffect:
			t.Fatalf("v2 app got %s", wsproto.EnumNamesMessage[env.MessageType()])
		}
	}
}

// TestRealtimeMinAppKick: a space with min_app turns an older app away with
// a Kick that names the version, then leaves the socket open for the app to
// close (rt.KickGrace): closing at once let Godot's WebSocketPeer drop the
// Kick, and a 0.2.1 app showed "connection lost". A new enough app joins.
func TestRealtimeMinAppKick(t *testing.T) {
	srv := startServerFiles(t, handlerOptions{Realtime: config.Realtime{MaxConnsPerIP: 3}}, map[string]string{
		"plaza/space.json":       `{"format":"webspace/1","title":"Plaza","scene":{"url":"scene.glb"},"logic":"logic.json"}`,
		"plaza/logic.json":       `{"format": "webspace-logic/1", "min_app": "0.3.0"}`,
		"plaza/logic/rules.json": `{"format": "webspace-rules/1", "rules": []}`,
	})
	old, _ := sendHello(t, srv, protogo.Hello{Name: "Old", ClientVersion: "0.2.1 (Android)", Protocol: 3}, nil)
	reason, msg, ok := protogo.ReadKick(old.next(wsproto.MessageKick))
	if !ok || reason != wsproto.KickReasonProtocolMismatch || !strings.Contains(msg, "0.3.0 or newer") {
		t.Fatalf("kick %v %q", reason, msg)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 300*time.Millisecond)
	_, _, err := old.conn.Read(ctx)
	cancel()
	if st := websocket.CloseStatus(err); st != -1 {
		t.Fatalf("server closed (%v) before the app could: %v", st, err)
	}

	if _, w, _ := connectWith(t, srv, protogo.Hello{Name: "Ada", ClientVersion: "0.3.0 (Linux)", Protocol: 4}, nil); w.YourID == 0 {
		t.Fatalf("welcome %+v", w)
	}
}
