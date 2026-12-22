package room

import (
	"errors"
	"sort"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/textclean"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// What the admin page sees of rooms and what it can do to them beyond
// kicks and bans (0.4.0 R-C): who is where with which app, a room's own
// tick time and recent chat, a line to one room or one person, closing a
// room, and the day's peak.

// User is one member of a room, for the admin page.
type User struct {
	ID   uint32 `json:"id"`
	Name string `json:"name"`
	Key  string `json:"key"`
	// Role is "owner", "moderator" or "" (wsd.toml and granted roles).
	Role string `json:"role,omitempty"`
	// App is the app's client_version, such as "0.3.1 (Android)".
	App    string    `json:"app,omitempty"`
	PingMs float64   `json:"ping_ms"` // WebSocket round trip; 0 before the first
	Joined time.Time `json:"joined"`
}

// Detail is an open room with its members.
type Detail struct {
	Space    string `json:"space"`
	Instance uint16 `json:"instance"`
	Users    []User `json:"users"`
	// Logic is the room's logic status: "" (none), "on", "off: ..." or
	// "paused: ...".
	Logic string `json:"logic,omitempty"`
	// TickP95Ms is the 95th percentile of the room's last ticks.
	TickP95Ms float64 `json:"tick_p95_ms"`
	// Chat is the room's last ChatMemory lines, oldest first.
	Chat []ChatLine `json:"chat"`
}

// roomTickSamples is how many recent ticks a room's own tick time covers
// (about 13 s at 20 Hz).
const roomTickSamples = 256

// roomList is a room's answer to evList; Users is nil when the room has
// shut down.
type roomList struct {
	Users   []User
	Chat    []ChatLine
	TickP95 time.Duration
}

// listing answers evList, on the room goroutine.
func (r *Room) listing() roomList {
	out := roomList{Users: make([]User, len(r.clients)), Chat: append([]ChatLine{}, r.chatLog...)}
	for i, x := range r.clients {
		out.Users[i] = User{ID: x.id, Name: x.Name, Key: x.Key, Role: r.mgr.Role(x.Key).String(),
			App: x.Version, PingMs: float64(time.Duration(x.pingNanos.Load()).Microseconds()) / 1000, Joined: x.joinedAt}
	}
	n := min(r.tickN, roomTickSamples)
	if n > 0 {
		list := append([]time.Duration(nil), r.tickTimes[:n]...)
		sort.Slice(list, func(i, j int) bool { return list[i] < list[j] })
		out.TickP95 = list[(n*95)/100]
	}
	return out
}

func (r *Room) byID(id uint32) *Client {
	for _, c := range r.clients {
		if c.id == id {
			return c
		}
	}
	return nil
}

// withReason adds the reason someone gave to a kick message.
func withReason(msg, reason string) string {
	if reason = strings.TrimSpace(reason); reason != "" {
		return msg + ": " + reason
	}
	return msg
}

// Details lists the open rooms with their members, sorted by space and
// instance. Each room answers from its own goroutine, so this waits at most
// one event per room; a room that closes meanwhile is left out.
func (m *Manager) Details() []Detail {
	m.mu.Lock()
	rooms := m.allLocked()
	m.mu.Unlock()
	out := make([]Detail, 0, len(rooms))
	for _, r := range rooms {
		ch := make(chan roomList, 1)
		if !r.post(event{kind: evList, list: ch}) {
			continue
		}
		select {
		case l := <-ch:
			if l.Users != nil {
				out = append(out, Detail{Space: r.space.Path, Instance: r.instance, Users: l.Users, Logic: r.LogicStatus(),
					TickP95Ms: float64(l.TickP95.Microseconds()) / 1000, Chat: l.Chat})
			}
		case <-r.exited:
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Space != out[j].Space {
			return out[i].Space < out[j].Space
		}
		return out[i].Instance < out[j].Instance
	})
	return out
}

func (m *Manager) room(space string, instance uint16) *Room {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, r := range m.rooms[space] {
		if r.instance == instance {
			return r
		}
	}
	return nil
}

// cleanLine is a server line as chat carries it: cleaned and clipped; ""
// sends nothing.
func cleanLine(text string) string {
	text = strings.TrimSpace(textclean.Clean(text, false))
	if r := []rune(text); len(r) > contract.MaxChatRunes {
		text = string(r[:contract.MaxChatRunes])
	}
	return text
}

// Message sends a server chat line to one room (id 0) or one person in it.
// It reports whether the room was there to take it.
func (m *Manager) Message(space string, instance uint16, id uint32, text string) bool {
	text = cleanLine(text)
	r := m.room(space, instance)
	return text != "" && r != nil && r.post(event{kind: evBroadcast, text: text, target: id})
}

// CloseRoom sends everyone in a room away with a kick that names reason;
// the room retires once empty. It reports whether the room was open.
func (m *Manager) CloseRoom(space string, instance uint16, reason string) bool {
	r := m.room(space, instance)
	return r != nil && r.post(event{kind: evClose, text: reason})
}

// KickWith is Kick with a reason the person sees.
func (m *Manager) KickWith(space string, instance uint16, id uint32, reason string) {
	if r := m.room(space, instance); r != nil {
		r.post(event{kind: evKick, target: id, reason: wsproto.KickReasonKicked, text: reason})
	}
}

// TickRate is the rooms' ticks per second.
func (m *Manager) TickRate() int { return m.opt.TickRate }

// PeakToday is the most people in rooms at once since local midnight.
func (m *Manager) PeakToday() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.peakDay != dayOf(m.now()) {
		return m.seatedLocked()
	}
	return m.peak
}

func dayOf(t time.Time) string { return t.Local().Format(time.DateOnly) }

// notePeak updates the day's peak; under m.mu, after a seat is taken.
func (m *Manager) notePeak() {
	day, n := dayOf(m.now()), m.seatedLocked()
	if day != m.peakDay {
		m.peakDay, m.peak = day, n
	} else if n > m.peak {
		m.peak = n
	}
}

func (m *Manager) seatedLocked() int {
	n := 0
	for _, list := range m.rooms {
		for _, r := range list {
			n += r.seats
		}
	}
	return n
}

// RoomCanvases is an open room's build canvases, for the admin page's
// Builds tab (0.4.0 M21.24).
type RoomCanvases struct {
	Space    string         `json:"space"`
	Instance uint16         `json:"instance"`
	Canvases []CanvasDetail `json:"canvases"`
}

// CanvasDetail is a canvas with its owner's name when they are in the room.
type CanvasDetail struct {
	logic.AdminCanvas
	OwnerName string `json:"owner_name,omitempty"`
}

// do runs fn on r's goroutine and waits for it; false if the room closed.
func (r *Room) do(fn func()) bool {
	done := make(chan struct{})
	if !r.post(event{kind: evDo, do: func() { fn(); close(done) }}) {
		return false
	}
	select {
	case <-done:
		return true
	case <-r.exited:
		return false
	}
}

// Canvases lists the canvases of every open room that has any, sorted by
// space and instance.
func (m *Manager) Canvases() []RoomCanvases {
	m.mu.Lock()
	rooms := m.allLocked()
	m.mu.Unlock()
	out := []RoomCanvases{}
	for _, r := range rooms {
		var list []CanvasDetail
		ok := r.do(func() {
			if r.engine == nil {
				return
			}
			names := map[string]string{}
			for _, c := range r.clients {
				if c.Key != "" {
					names[logic.KeyID(c.Key)] = c.Name
				}
			}
			for _, cv := range r.engine.AdminCanvases() {
				list = append(list, CanvasDetail{AdminCanvas: cv, OwnerName: names[cv.Owner]})
			}
		})
		if ok && len(list) > 0 {
			out = append(out, RoomCanvases{Space: r.space.Path, Instance: r.instance, Canvases: list})
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Space != out[j].Space {
			return out[i].Space < out[j].Space
		}
		return out[i].Instance < out[j].Instance
	})
	return out
}

// ErrNoRoom: no such open room.
var ErrNoRoom = errors.New("no such room")

// ClearCanvas empties a canvas in one open room (the admin page's Clear);
// everyone there sees it at once.
func (m *Manager) ClearCanvas(space string, instance uint16, canvas string) error {
	r := m.room(space, instance)
	if r == nil {
		return ErrNoRoom
	}
	var err error
	if !r.do(func() {
		if r.engine == nil {
			err = errors.New("this room runs no logic")
			return
		}
		err = r.engine.ClearCanvas(canvas)
	}) {
		return ErrNoRoom
	}
	return err
}
