package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"testing"

	"github.com/josephlee222/webspace/server/internal/admin"
	"github.com/josephlee222/webspace/server/internal/room"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// TestAdminSeesAndKicksUsers runs the admin API against a real server with a
// real realtime client.
func TestAdminSeesAndKicksUsers(t *testing.T) {
	srv := startServer(t)
	a, wa := connect(t, srv, "Ada")

	resp, err := http.Get(srv.URL + "/admin/api/rooms")
	if err != nil {
		t.Fatal(err)
	}
	var rooms []room.Detail
	_ = json.NewDecoder(resp.Body).Decode(&rooms)
	resp.Body.Close()
	if len(rooms) != 1 || rooms[0].Space != "/plaza" || len(rooms[0].Users) != 1 || rooms[0].Users[0].Name != "Ada" {
		t.Fatalf("rooms %+v", rooms)
	}

	body, _ := json.Marshal(admin.KickRequest{Space: "/plaza", Instance: rooms[0].Instance, ID: wa.YourID})
	req, _ := http.NewRequest(http.MethodPost, srv.URL+"/admin/api/kick", bytes.NewReader(body))
	req.Header.Set(admin.CSRFHeader, "1")
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("kick: %d", resp.StatusCode)
	}
	if reason, _, _ := protogo.ReadKick(a.next(wsproto.MessageKick)); reason != wsproto.KickReasonKicked {
		t.Fatalf("kick reason %v", reason)
	}

	// The site does not serve /admin as a space path, and the page loads.
	resp, err = http.Get(srv.URL + "/admin/")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || resp.Header.Get("Content-Type") != "text/html; charset=utf-8" {
		t.Fatalf("page: %d %s", resp.StatusCode, resp.Header.Get("Content-Type"))
	}
}
