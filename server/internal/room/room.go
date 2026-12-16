// Package room runs the realtime rooms: one goroutine per room instance owns
// all of that room's state, so nothing in a room needs a lock.
//
// A room is opened when the first user joins a space and closed IdleClose
// after the last one leaves. When a room is full (max_users), the next user
// gets a new instance of the same space, so crowds never overload one room.
//
// The socket layer (package rt) talks to a room through a Client: it calls
// Join, then Input, Chat, Emote and Leave, and copies Client.Out to the
// socket until Client.Done closes. Tests drive rooms with fake clients the
// same way.
package room

import (
	"errors"
	"sync"
	"time"
	"unicode/utf8"

	flatbuffers "github.com/google/flatbuffers/go"

	protogo "github.com/josephlee222/webspace/proto/go"
	"github.com/josephlee222/webspace/proto/go/wsproto"
)

// Defaults for Options left at zero.
const (
	DefaultTickRate  = 20
	DefaultIdleClose = 60 * time.Second
	DefaultQueue     = 64
	DefaultMaxSpeed  = 10 // m/s, sent to clients; enforced in M4-B
	MaxChatRunes     = 500
)

// ErrClosed is returned when the manager is shutting down.
var ErrClosed = errors.New("room: server is shutting down")

// Options tune a Manager. Zero values mean the defaults above.
type Options struct {
	TickRate  int           // snapshots per second
	IdleClose time.Duration // close an empty room after this long
	MaxSpeed  float32
}

// Space is what a room needs to know about the space it runs.
type Space struct {
	Path     string
	MaxUsers int
	Bounds   protogo.Bounds
}

// Client is one connected user, seen from the room side.
type Client struct {
	Key, Name, AvatarURL string

	out      chan []byte
	done     chan struct{}
	doneOnce sync.Once

	// Owned by the room goroutine after Join.
	id       uint32
	state    protogo.Avatar
	hasState bool
	lastSeq  uint32
}

// NewClient makes a client with an outgoing queue of queue frames
// (DefaultQueue when queue <= 0).
func NewClient(key, name, avatarURL string, queue int) *Client {
	if queue <= 0 {
		queue = DefaultQueue
	}
	return &Client{Key: key, Name: name, AvatarURL: avatarURL, out: make(chan []byte, queue), done: make(chan struct{})}
}

// Out carries the frames to send to this client.
func (c *Client) Out() <-chan []byte { return c.out }

// Done closes when the room has dropped the client (kick, replace, shutdown).
// The socket layer then sends what is left in Out and closes the socket.
func (c *Client) Done() <-chan struct{} { return c.done }

// Send queues a frame without blocking. It reports false when the queue is
// full. The socket layer uses it for Pong.
func (c *Client) Send(frame []byte) bool {
	select {
	case c.out <- frame:
		return true
	default:
		return false
	}
}

func (c *Client) finish() { c.doneOnce.Do(func() { close(c.done) }) }

type eventKind uint8

const (
	evJoin eventKind = iota
	evLeave
	evInput
	evChat
	evEmote
)

type event struct {
	kind   eventKind
	client *Client
	input  protogo.Input
	text   string
	emote  uint16
	joined chan struct{} // evJoin: closed once the Welcome is queued
}

// Room is one running instance of a space.
type Room struct {
	mgr      *Manager
	space    Space
	instance uint16
	events   chan event
	exited   chan struct{}

	seats   int  // guarded by mgr.mu
	closing bool // guarded by mgr.mu

	// Owned by the room goroutine.
	clients    []*Client
	nextID     uint32
	tick       uint32
	emptySince time.Time
	b          *flatbuffers.Builder
	avatars    []protogo.Avatar
}

// Instance is the room's instance number within its space, from 1.
func (r *Room) Instance() uint16 { return r.instance }

// Space is the room's space.
func (r *Room) Space() Space { return r.space }

// post delivers an event unless the room has exited. It reports whether the
// room took it.
func (r *Room) post(ev event) bool {
	select {
	case r.events <- ev:
		return true
	case <-r.exited:
		return false
	}
}

// Leave removes c from the room. Safe to call more than once and after a kick.
func (r *Room) Leave(c *Client) { r.post(event{kind: evLeave, client: c}) }

// Input records c's latest avatar state.
func (r *Room) Input(c *Client, in protogo.Input) { r.post(event{kind: evInput, client: c, input: in}) }

// Chat sends text from c to everyone in the room.
func (r *Room) Chat(c *Client, text string) { r.post(event{kind: evChat, client: c, text: text}) }

// Emote sends an emote from c to everyone in the room.
func (r *Room) Emote(c *Client, id uint16) { r.post(event{kind: evEmote, client: c, emote: id}) }

func (r *Room) run() {
	defer close(r.exited)
	opt := r.mgr.opt
	t := time.NewTicker(time.Second / time.Duration(opt.TickRate))
	defer t.Stop()
	r.emptySince = r.mgr.now()
	for {
		select {
		case ev := <-r.events:
			r.handle(ev)
		case <-t.C:
			if len(r.clients) == 0 {
				if r.mgr.now().Sub(r.emptySince) >= opt.IdleClose && r.mgr.retire(r) {
					r.drain()
					return
				}
				continue
			}
			r.tick++
			r.broadcastSnapshot()
		case <-r.mgr.stop:
			for len(r.clients) > 0 {
				r.drop(r.clients[0], wsproto.KickReasonServerShutdown, "server is shutting down")
			}
			r.drain()
			return
		}
	}
}

// drain answers events that raced with shutdown. A join among them is
// refused: its client is finished at once.
func (r *Room) drain() {
	for {
		select {
		case ev := <-r.events:
			if ev.joined != nil {
				ev.client.finish()
				close(ev.joined)
			}
		default:
			return
		}
	}
}

func (r *Room) index(c *Client) int {
	for i, x := range r.clients {
		if x == c {
			return i
		}
	}
	return -1
}

func (r *Room) handle(ev event) {
	c := ev.client
	if ev.kind == evJoin {
		r.join(c)
		close(ev.joined)
		return
	}
	if r.index(c) < 0 {
		return // already gone (kicked or left)
	}
	switch ev.kind {
	case evLeave:
		r.remove(c)
	case evInput:
		st := ev.input.State
		st.ID = c.id // a client only ever moves its own avatar
		c.state, c.hasState, c.lastSeq = st, true, ev.input.Seq
	case evChat:
		if n := utf8.RuneCountInString(ev.text); n == 0 || n > MaxChatRunes || !utf8.ValidString(ev.text) {
			r.reliable(c, protogo.EncodeError(r.b, wsproto.ErrorCodeTooLong, "chat must be 1 to 500 characters"))
			return
		}
		r.broadcast(protogo.EncodeChat(r.b, c.id, ev.text), nil)
	case evEmote:
		r.broadcast(protogo.EncodeEmote(r.b, c.id, ev.emote), nil)
	}
}

func (r *Room) join(c *Client) {
	// One seat per key: a second connection replaces the first (the same
	// user reconnecting, or on a second device).
	for _, old := range r.clients {
		if old.Key == c.Key {
			r.drop(old, wsproto.KickReasonReplaced, "signed in from another connection")
			break
		}
	}
	r.nextID++
	c.id = r.nextID
	users := make([]protogo.User, 0, len(r.clients)+1)
	for _, x := range r.clients {
		users = append(users, protogo.User{ID: x.id, Name: x.Name, AvatarURL: x.AvatarURL, Key: x.Key})
	}
	users = append(users, protogo.User{ID: c.id, Name: c.Name, AvatarURL: c.AvatarURL, Key: c.Key})
	r.clients = append(r.clients, c)
	welcome := protogo.Welcome{
		YourID: c.id, TickRate: uint8(r.mgr.opt.TickRate), Bounds: r.space.Bounds,
		ServerTimeUS: uint64(r.mgr.now().UnixMicro()), Instance: r.instance,
		MaxSpeed: r.mgr.opt.MaxSpeed, Users: users,
		Snapshot: protogo.Snapshot{Tick: r.tick, Avatars: r.collect(c)},
	}
	if !r.reliable(c, protogo.EncodeWelcome(r.b, welcome)) {
		return
	}
	r.broadcast(protogo.EncodeJoin(r.b, users[len(users)-1]), c)
	r.mgr.log.Debug("join", "space", r.space.Path, "instance", r.instance, "id", c.id, "users", len(r.clients))
}

// remove takes c out of the room, tells the others and frees its seat.
func (r *Room) remove(c *Client) {
	i := r.index(c)
	if i < 0 {
		return
	}
	r.clients = append(r.clients[:i], r.clients[i+1:]...)
	c.finish()
	r.mgr.release(r)
	if len(r.clients) == 0 {
		r.emptySince = r.mgr.now()
	}
	r.broadcast(protogo.EncodeLeave(r.b, c.id), nil)
	r.mgr.log.Debug("leave", "space", r.space.Path, "instance", r.instance, "id", c.id, "users", len(r.clients))
}

// drop kicks c with a reason, best effort, then removes it.
func (r *Room) drop(c *Client, reason wsproto.KickReason, msg string) {
	c.Send(copyFrame(protogo.EncodeKick(r.b, reason, msg)))
	r.remove(c)
}

// reliable queues a frame that must arrive (Welcome, Join, Leave, Chat). A
// client too slow to take it is dropped: its view would be wrong otherwise.
func (r *Room) reliable(c *Client, frame []byte) bool {
	if c.Send(copyFrame(frame)) {
		return true
	}
	r.remove(c)
	return false
}

// broadcast sends one frame to every client except skip. The frame is
// copied once and shared: clients only read it.
func (r *Room) broadcast(frame []byte, skip *Client) {
	shared := copyFrame(frame)
	var slow []*Client
	for _, c := range r.clients {
		if c != skip && !c.Send(shared) {
			slow = append(slow, c)
		}
	}
	for _, c := range slow {
		r.remove(c)
	}
}

// collect gathers the avatar states of everyone but skip.
func (r *Room) collect(skip *Client) []protogo.Avatar {
	r.avatars = r.avatars[:0]
	for _, c := range r.clients {
		if c != skip && c.hasState {
			r.avatars = append(r.avatars, c.state)
		}
	}
	return r.avatars
}

// broadcastSnapshot sends each client the full state of everyone else.
// Snapshots are not reliable: a full queue skips one, and the next one
// carries the full state again. (Interest management and deltas: M4-B.)
func (r *Room) broadcastSnapshot() {
	for _, c := range r.clients {
		snap := protogo.Snapshot{Tick: r.tick, LastInputSeq: c.lastSeq, Avatars: r.collect(c)}
		c.Send(copyFrame(protogo.EncodeSnapshot(r.b, snap)))
	}
}

func copyFrame(f []byte) []byte { return append([]byte(nil), f...) }
