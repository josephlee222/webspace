package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/room"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

func adminPost(t *testing.T, srv string, path, body string) int {
	t.Helper()
	req, _ := http.NewRequest("POST", srv+"/admin/api/"+path, strings.NewReader(body))
	req.Header.Set("X-WSD-Admin", "1")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	return resp.StatusCode
}

// The tabbed admin page's room view: who is in a room with which app, their
// ping and when they joined, the room's chat; a line to one person; closing
// the room.
func TestAdminRoomDetailsMessageAndClose(t *testing.T) {
	srv := startServerWith(t, handlerOptions{Realtime: config.Realtime{MaxConnsPerIP: 3}})
	a, wa := connectWith2(t, srv, "Ada", "0.4.0 (Linux)")
	b, _ := connectWith2(t, srv, "Bo", "0.3.1 (Android)")
	a.next(wsproto.MessageJoin)

	a.send(protogo.EncodeChat(a.b, 0, "hello room"))
	b.next(wsproto.MessageChat)

	if c := adminPost(t, srv.URL, "message", `{"space":"/plaza","instance":1,"id":`+strconv.Itoa(int(wa.YourID))+`,"text":"just you"}`); c != 200 {
		t.Fatalf("message: %d", c)
	}
	// Ada's own line comes back first.
	for {
		from, text, _ := protogo.ReadChat(a.next(wsproto.MessageChat))
		if from == 0 {
			if text != "just you" {
				t.Fatalf("server line %q", text)
			}
			break
		}
	}

	// Ada keeps reading, as an app does: that answers the server's
	// WebSocket ping, whenever it comes.
	go func() {
		for {
			if _, _, err := a.conn.Read(t.Context()); err != nil {
				return
			}
		}
	}()

	var rooms []room.Detail
	deadline := time.Now().Add(3 * time.Second)
	for {
		resp, err := http.Get(srv.URL + "/admin/api/rooms")
		if err != nil {
			t.Fatal(err)
		}
		rooms = nil
		_ = json.NewDecoder(resp.Body).Decode(&rooms)
		resp.Body.Close()
		if len(rooms) == 1 && len(rooms[0].Users) == 2 && rooms[0].Users[0].PingMs > 0 || time.Now().After(deadline) {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	if len(rooms) != 1 || len(rooms[0].Users) != 2 {
		t.Fatalf("rooms %+v", rooms)
	}
	ada := rooms[0].Users[0]
	if ada.Name != "Ada" || ada.App != "0.4.0 (Linux)" || ada.Joined.IsZero() || ada.PingMs <= 0 {
		t.Fatalf("Ada as listed: %+v", ada)
	}
	if len(rooms[0].Chat) != 1 || rooms[0].Chat[0].Text != "hello room" {
		t.Fatalf("chat %+v", rooms[0].Chat)
	}

	if c := adminPost(t, srv.URL, "close", `{"space":"/plaza","instance":1,"reason":"maintenance"}`); c != 200 {
		t.Fatalf("close: %d", c)
	}
	reason, msg, _ := protogo.ReadKick(b.next(wsproto.MessageKick))
	if reason != wsproto.KickReasonKicked || !strings.Contains(msg, "maintenance") {
		t.Fatalf("kick %v %q", reason, msg)
	}
}

func connectWith2(t *testing.T, srv *httptest.Server, name, app string) (*rtClient, protogo.Welcome) {
	t.Helper()
	c, w, _ := connectWith(t, srv, protogo.Hello{Name: name, ClientVersion: app}, nil)
	return c, w
}
