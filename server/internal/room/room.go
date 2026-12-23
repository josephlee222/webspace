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
	"math/rand/v2"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode/utf8"

	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/modstate"
	"github.com/josephlee222/webspace/server/internal/saved"
	"github.com/josephlee222/webspace/server/internal/textclean"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// Defaults for Options left at zero.
const (
	DefaultTickRate  = 20
	DefaultIdleClose = 60 * time.Second
	DefaultQueue     = 64
	DefaultMaxSpeed  = 10 // m/s; avatars run at 4.5
)

// Join errors.
var (
	ErrClosed = errors.New("room: server is shutting down")
	ErrBanned = errors.New("room: banned from this server")
)

// Options tune a Manager. Zero values mean the defaults above.
type Options struct {
	TickRate  int           // snapshots per second
	IdleClose time.Duration // close an empty room after this long
	MaxSpeed  float32
	// Logic loads a space's logic when a room opens; nil: no logic.
	Logic LogicLoader
	// Saved keeps the variables a space's rules save; nil: they last as long
	// as the room.
	Saved *saved.Registry
	// Throwaway, when set, names spaces whose rooms save nothing (creator
	// drafts): their saved variables start empty and last as long as the room.
	Throwaway func(space string) bool
	// Roles gives a key's wsd.toml role; nil: nobody has one. Roles granted on
	// the admin page (Mod) add to it.
	Roles func(key string) Role
	// Places gives a space's spawn points by name, and where people arrive
	// as "", for stand-in players (standins.go); nil: they start at the
	// middle of the space.
	Places func(space string) map[string]Place
	// Mod keeps bans, granted roles and space mutes; nil: a memory-only state.
	Mod *modstate.State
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
	// Protocol is the version the client speaks (set before Join); logic
	// messages go only to LogicProtocol and up.
	Protocol uint16
	// Addr is the client address the socket came from (set before Join),
	// for address bans.
	Addr string
	// Version is the app's client_version from its Hello ("0.3.0
	// (Android)"), for logic.json min_app.
	Version string

	// pingNanos is the last WebSocket ping round trip (rt measures it), 0
	// before the first; any goroutine.
	pingNanos atomic.Int64

	out      chan []byte
	done     chan struct{}
	doneOnce sync.Once

	// Owned by the room goroutine after Join.
	id        uint32
	joinedAt  time.Time
	state     protogo.Avatar
	hasState  bool
	lastSeq   uint32
	obs       observer
	move      mover
	corrected bool // send the client its own state: a refused move
	inputs    bucket
	chats     bucket
	emotes    bucket
	logicIn   bucket
	editsIn   bucket // Build inputs (canvas.go)
	keyID     string // logic.KeyID(Key), for canvas builders and owners
	strikes   bucket // tokens = strikes left before a RateLimited kick
	lastError time.Time
	standIn   *standIn // nil for a real person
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
// The socket layer then sends what is left in Out, lets the app close the
// socket (rt.KickGrace) and closes it.
func (c *Client) Done() <-chan struct{} { return c.done }

// Send queues a frame without blocking. It reports false when the queue is
// full. The socket layer uses it for Pong.
func (c *Client) Send(frame []byte) bool {
	if c.standIn != nil {
		return true // nobody reads it
	}
	select {
	case c.out <- frame:
		return true
	default:
		return false
	}
}

// Finished reports whether the room has dropped the client.
func (c *Client) Finished() bool {
	select {
	case <-c.done:
		return true
	default:
		return false
	}
}

// SetPing records the connection's latest round trip (rt measures it
// with WebSocket pings, which every app answers by itself). Windows' clock
// moves in steps of up to a few milliseconds, so a fast round trip can
// measure 0 there: it counts as a microsecond, because 0 means not measured.
func (c *Client) SetPing(d time.Duration) { c.pingNanos.Store(int64(max(d, time.Microsecond))) }

func (c *Client) finish() { c.doneOnce.Do(func() { close(c.done) }) }

type eventKind uint8

const (
	evJoin eventKind = iota
	evLeave
	evInput
	evChat
	evEmote
	evKick
	evList
	evLogic
	evDebug
	evModerate
	evReport
	evBroadcast
	evClose
	evDo
)

type event struct {
	kind   eventKind
	client *Client
	input  protogo.Input
	text   string
	emote  uint16
	reason wsproto.KickReason // evKick: why
	target uint32             // evKick: user id, or 0 to match key
	key    string             // evKick: public key
	logic  protogo.LogicInput // evLogic
	joined chan struct{}      // evJoin: closed once the Welcome is queued
	list   chan roomList      // evList: gets the room's users and recent chat
	debug  chan LogicDebug    // evDebug: gets the room's logic state
	mod    *modRequest        // evModerate
	report *reportRequest     // evReport
	do     func()             // evDo: runs on the room goroutine
}

// tickWork is one tick: logic, then the snapshot when anyone is here. It
// reports true when the room retired (empty for IdleClose).
func (r *Room) tickWork(opt Options) bool {
	r.updateStandIns(r.mgr.now())
	if r.engine != nil {
		// Logic runs on while the room is empty, so a game can time out
		// back to its lobby.
		r.engine.Tick(r.roomClock(r.mgr.now()))
	}
	if len(r.clients) == 0 {
		if r.engine != nil {
			r.engine.TakeCanvasBatches() // nobody to tell
			r.flushLogic()
		}
		return r.mgr.now().Sub(r.emptySince) >= opt.IdleClose && r.mgr.retire(r)
	}
	r.tick++
	r.broadcastSnapshot()
	r.flushCanvasEdits()
	if r.tick%r.logicEvery() == 0 {
		r.flushLogic()
	}
	return false
}

// Room is one running instance of a space.
type Room struct {
	lastTick atomic.Int64 // unix nanos of the last tick, for health checks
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
	world      world
	chatLog    []ChatLine // the last ChatMemory lines, for reports
	tickTimes  [roomTickSamples]time.Duration
	tickN      int

	// Space logic (logic.go); engine is nil for spaces without logic.
	engine      *logic.Engine
	saved       *saved.Link // nil unless the space saves variables
	opened      time.Time   // zero of the engine's clock
	logicPaused bool
	logicStatus atomic.Value // string, read by the admin page

	// Stand-in players (standins.go): how many are asked for and here.
	wantStandIns, standIns int
	places                 map[string]Place // loaded with the first one
	rnd                    *rand.Rand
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
	r.lastTick.Store(r.emptySince.UnixNano())
	r.openLogic(r.emptySince)
	defer r.saved.Close() // after the last Leave: the space's last room writes its data
	for {
		select {
		case ev := <-r.events:
			r.handle(ev)
		case <-t.C:
			start := time.Now()
			r.mgr.ticks.Add(1)
			r.lastTick.Store(r.mgr.now().UnixNano())
			retired := r.tickWork(opt)
			took := time.Since(start)
			r.mgr.tickTimes.add(took)
			r.tickTimes[r.tickN%roomTickSamples] = took
			r.tickN++
			if retired {
				r.drain()
				return
			}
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
			if ev.list != nil {
				ev.list <- roomList{}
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
	if ev.kind == evKick {
		r.kickWhere(ev)
		return
	}
	if ev.kind == evDebug {
		ev.debug <- r.logicDebug()
		return
	}
	if ev.kind == evDo {
		ev.do()
		return
	}
	if ev.kind == evModerate {
		r.moderate(ev.mod)
		return
	}
	if ev.kind == evReport {
		r.reportContext(ev.report)
		return
	}
	if ev.kind == evBroadcast {
		// A chat line from id 0, which no person has: apps from 0.4.0 show
		// it as the server's, older ones as "#0". target: one person only.
		frame := protogo.EncodeChat(r.b, 0, ev.text)
		if ev.target == 0 {
			r.broadcast(frame, nil)
		} else if x := r.byID(ev.target); x != nil {
			r.reliable(x, frame)
		}
		return
	}
	if ev.kind == evClose {
		for len(r.clients) > 0 {
			c := r.clients[0]
			switch {
			case ev.reason != wsproto.KickReasonSpaceUpdated:
				r.drop(c, wsproto.KickReasonKicked, withReason("the server owner closed this room", ev.text))
			case c.Protocol >= CanvasProtocol:
				r.drop(c, wsproto.KickReasonSpaceUpdated, ev.text)
			default:
				r.drop(c, wsproto.KickReasonRoomClosed, ev.text)
			}
		}
		return
	}
	if ev.kind == evList {
		ev.list <- r.listing()
		return
	}
	if r.index(c) < 0 {
		return // already gone (kicked or left)
	}
	now := r.mgr.now()
	switch ev.kind {
	case evLeave:
		r.remove(c)
	case evInput:
		if !c.inputs.take(now, InputRate, InputBurst) {
			return // the poses of a network stall, all at once; the next one is newer
		}
		r.applyInput(c, ev.input, now)
	case evChat:
		if !c.chats.take(now, ChatRate, ChatBurst) {
			r.strike(c, now, true)
			return
		}
		text := ""
		if utf8.ValidString(ev.text) && utf8.RuneCountInString(ev.text) <= contract.MaxChatRunes {
			text = strings.TrimSpace(textclean.Clean(ev.text, false))
		}
		if text == "" {
			r.reliable(c, protogo.EncodeError(r.b, wsproto.ErrorCodeTooLong, "chat must be 1 to 500 characters"))
			return
		}
		if r.mgr.opt.Mod.Muted(r.space.Path, c.Key) {
			r.reliable(c, protogo.EncodeError(r.b, wsproto.ErrorCodeNotAllowed, MutedMessage))
			return
		}
		r.remember(c, text, now)
		r.broadcast(protogo.EncodeChat(r.b, c.id, text), nil)
	case evEmote:
		if !c.emotes.take(now, EmoteRate, EmoteBurst) {
			r.strike(c, now, true)
			return
		}
		r.broadcast(protogo.EncodeEmote(r.b, c.id, ev.emote), nil)
	case evLogic:
		r.handleLogic(c, ev.logic, now)
	}
}

// applyInput takes a client's new state if the move is plausible. A refused
// move keeps the old state and sends it back to the client (a correction)
// in the next snapshot.
func (r *Room) applyInput(c *Client, in protogo.Input, now time.Time) {
	c.obs.ack(in.AckTick, r.tick)
	st := in.State
	st.ID = c.id // a client only ever moves its own avatar
	if c.hasState {
		from, to := metres(c.state.Pos, r.space.Bounds), metres(st.Pos, r.space.Bounds)
		if !c.move.allow(now, from, to, st.Flags&FlagTeleport != 0, float64(r.mgr.opt.MaxSpeed)) {
			c.corrected = true
			c.lastSeq = in.Seq
			if now.Sub(c.lastError) >= time.Second {
				c.lastError = now
				r.reliable(c, protogo.EncodeError(r.b, wsproto.ErrorCodeInvalidMove, "move refused"))
			}
			return
		}
	}
	if !c.hasState {
		c.move.start(now)
	}
	st.Flags &^= FlagTeleport // others see the arrival, not the flag
	c.state, c.hasState, c.lastSeq = st, true, in.Seq
	if r.engine != nil {
		r.engine.Move(c.id, metres(st.Pos, r.space.Bounds))
	}
}

// strike counts a refused message. Too many in a short time is a kick.
func (r *Room) strike(c *Client, now time.Time, tell bool) {
	if !c.strikes.take(now, 1, MaxStrikes) {
		r.drop(c, wsproto.KickReasonRateLimited, "too many messages")
		return
	}
	if tell && now.Sub(c.lastError) >= time.Second {
		c.lastError = now
		r.reliable(c, protogo.EncodeError(r.b, wsproto.ErrorCodeRateLimited, "slow down"))
	}
}

// kickWhere drops every client matching a kick event, by id or by key.
func (r *Room) kickWhere(ev event) {
	for i := 0; i < len(r.clients); {
		c := r.clients[i]
		if (ev.target != 0 && c.id == ev.target) || (ev.target == 0 && c.Key == ev.key) {
			msg := "removed by the server owner"
			if ev.reason == wsproto.KickReasonBanned {
				msg = "banned by the server owner"
			}
			r.drop(c, ev.reason, withReason(msg, ev.text))
			continue
		}
		i++
	}
}

func (r *Room) join(c *Client) {
	if r.engine != nil {
		if msg := tooOld(c.Version, r.engine.MinApp()); msg != "" {
			c.Send(copyFrame(protogo.EncodeKick(r.b, wsproto.KickReasonProtocolMismatch, msg)))
			c.finish()
			r.mgr.release(r)
			return
		}
	}
	// One seat per key: a second connection replaces the first (the same
	// user reconnecting, or on a second device).
	for _, old := range r.clients {
		if old.Key == c.Key {
			r.drop(old, wsproto.KickReasonReplaced, "signed in from another connection")
			break
		}
	}
	r.enter(c, r.mgr.now())
}

// enter gives c an id, tells it who is here and everyone else that it came.
func (r *Room) enter(c *Client, now time.Time) {
	r.nextID++
	c.id = r.nextID
	c.joinedAt = now
	c.keyID = logic.KeyID(c.Key)
	users := make([]protogo.User, 0, len(r.clients)+1)
	for _, x := range r.clients {
		users = append(users, protogo.User{ID: x.id, Name: x.Name, AvatarURL: x.AvatarURL, Key: x.Key})
	}
	users = append(users, protogo.User{ID: c.id, Name: c.Name, AvatarURL: c.AvatarURL, Key: c.Key})
	r.clients = append(r.clients, c)
	welcome := protogo.Welcome{
		YourID: c.id, TickRate: uint8(r.mgr.opt.TickRate), Bounds: r.space.Bounds,
		ServerTimeUS: uint64(now.UnixMicro()), Instance: r.instance,
		MaxSpeed: r.mgr.opt.MaxSpeed, Users: users, Protocol: c.Protocol,
		// A full state; deltas start once the client acks a snapshot tick.
		Snapshot: protogo.Snapshot{Tick: r.tick, Avatars: r.collect(c)},
	}
	if !r.reliable(c, protogo.EncodeWelcome(r.b, welcome)) {
		return
	}
	if r.engine != nil {
		r.engine.Join(c.id, c.Key, c.Name)
		if !r.sendFullLogic(c) {
			return
		}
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
	if r.engine != nil {
		r.engine.Leave(c.id)
	}
	if c.standIn != nil {
		r.standIns--
	} else {
		r.mgr.release(r)
	}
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

// broadcastSnapshot sends each client a delta snapshot of the avatars it is
// interested in (see interest.go). Snapshots are not reliable: a full queue
// skips one, and the client's next ack makes the following one cover it.
func (r *Room) broadcastSnapshot() {
	w := &r.world
	w.tick, w.tickRate, w.bounds = r.tick, float64(r.mgr.opt.TickRate), r.space.Bounds
	w.ids, w.states, w.pos = w.ids[:0], w.states[:0], w.pos[:0]
	for _, c := range r.clients { // clients are in id order
		if c.hasState {
			w.ids = append(w.ids, c.id)
			w.states = append(w.states, c.state)
			w.pos = append(w.pos, metres(c.state.Pos, r.space.Bounds))
		}
	}
	for _, c := range r.clients {
		if c.standIn != nil {
			continue
		}
		var at [3]float64
		if c.hasState {
			at = metres(c.state.Pos, r.space.Bounds)
		}
		avatars, removed, baseline := c.obs.build(w, c.id, at, c.hasState, c.id)
		if c.corrected {
			c.corrected = false
			avatars = append(avatars, c.state)
		}
		snap := protogo.Snapshot{Tick: r.tick, Baseline: baseline, LastInputSeq: c.lastSeq, Avatars: avatars, Removed: removed}
		frame := protogo.EncodeSnapshot(r.b, snap)
		if c.Send(copyFrame(frame)) {
			r.mgr.sent.Add(uint64(len(frame)))
		}
	}
}

func copyFrame(f []byte) []byte { return append([]byte(nil), f...) }
