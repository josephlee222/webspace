package room

import (
	"errors"
	"log/slog"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/proto/go/wsproto"
	"github.com/josephlee222/webspace/server/internal/modstate"
	"github.com/josephlee222/webspace/server/internal/textclean"
)

// Manager hands out seats in rooms, opening and closing instances as users
// come and go.
type Manager struct {
	log *slog.Logger
	opt Options
	now func() time.Time

	mu     sync.Mutex
	rooms  map[string][]*Room // space path -> open instances
	stop   chan struct{}
	closed bool
	wg     sync.WaitGroup
	// The address each key last joined from, for address bans (bounded:
	// cleared past MaxAddrs).
	lastAddr map[string]string

	ticks       atomic.Uint64 // room ticks run, all rooms
	sent        atomic.Uint64 // snapshot bytes queued, all clients
	logicErrors atomic.Uint64 // logic errors logged, all rooms
	tickTimes   tickRing      // how long recent ticks took
}

// NewManager creates a Manager.
func NewManager(log *slog.Logger, opt Options) *Manager {
	if opt.TickRate <= 0 {
		opt.TickRate = DefaultTickRate
	}
	if opt.IdleClose <= 0 {
		opt.IdleClose = DefaultIdleClose
	}
	if opt.MaxSpeed <= 0 {
		opt.MaxSpeed = DefaultMaxSpeed
	}
	m := &Manager{
		log: log, opt: opt, now: time.Now, rooms: map[string][]*Room{}, stop: make(chan struct{}),
		lastAddr: map[string]string{},
	}
	if m.opt.Mod == nil {
		m.opt.Mod = modstate.New(modstate.Config{Now: func() time.Time { return m.now() }, Log: log})
	}
	return m
}

// MaxAddrs bounds the remembered key -> address pairs.
const MaxAddrs = 65536

// Options returns the effective options.
func (m *Manager) Options() Options { return m.opt }

// Join seats c in an instance of sp with a free seat, opening a new
// instance when all are full, and returns once c's Welcome is queued.
func (m *Manager) Join(sp Space, c *Client) (*Room, error) {
	if sp.MaxUsers < 1 {
		sp.MaxUsers = 1
	}
	// Checked before taking mu: the first check may open the store.
	if m.Banned(c.Key) || m.BannedAddr(c.Addr) {
		return nil, ErrBanned
	}
	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		return nil, ErrClosed
	}
	if c.Addr != "" {
		if len(m.lastAddr) >= MaxAddrs {
			clear(m.lastAddr)
		}
		m.lastAddr[c.Key] = c.Addr
	}
	var r *Room
	used := map[uint16]bool{}
	for _, x := range m.rooms[sp.Path] {
		used[x.instance] = true
		// Settings changed by a config reload apply to new instances.
		if r == nil && !x.closing && x.seats < sp.MaxUsers && x.space == sp {
			r = x
		}
	}
	if r == nil {
		inst := uint16(1)
		for used[inst] {
			inst++
		}
		r = &Room{
			mgr: m, space: sp, instance: inst,
			events: make(chan event, 256), exited: make(chan struct{}),
			b: flatbuffers.NewBuilder(4096),
		}
		m.rooms[sp.Path] = append(m.rooms[sp.Path], r)
		m.wg.Add(1)
		go func() { defer m.wg.Done(); r.run() }()
		m.log.Info("room opened", "space", sp.Path, "instance", inst)
	}
	r.seats++
	m.mu.Unlock()

	joined := make(chan struct{})
	if !r.post(event{kind: evJoin, client: c, joined: joined}) {
		return nil, ErrClosed
	}
	<-joined
	return r, nil
}

// release frees one seat; called by the room goroutine.
func (m *Manager) release(r *Room) {
	m.mu.Lock()
	r.seats--
	m.mu.Unlock()
}

// retire removes an empty room. It reports false if a seat was taken in the
// meantime, in which case the room keeps running.
func (m *Manager) retire(r *Room) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if r.seats > 0 {
		return false
	}
	r.closing = true
	list := m.rooms[r.space.Path]
	for i, x := range list {
		if x == r {
			list = append(list[:i], list[i+1:]...)
			break
		}
	}
	if len(list) == 0 {
		delete(m.rooms, r.space.Path)
	} else {
		m.rooms[r.space.Path] = list
	}
	m.log.Info("room closed", "space", r.space.Path, "instance", r.instance)
	return true
}

// Stats is a snapshot of one open room, for logs and the admin page.
type Stats struct {
	Space    string
	Instance uint16
	Users    int
}

// User is one member of a room, for the admin page.
type User struct {
	ID   uint32 `json:"id"`
	Name string `json:"name"`
	Key  string `json:"key"`
}

// Detail is an open room with its members.
type Detail struct {
	Space    string `json:"space"`
	Instance uint16 `json:"instance"`
	Users    []User `json:"users"`
	// Logic is the room's logic status: "" (none), "on", "off: ..." or
	// "paused: ...".
	Logic string `json:"logic,omitempty"`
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
		ch := make(chan []User, 1)
		if !r.post(event{kind: evList, users: ch}) {
			continue
		}
		select {
		case users := <-ch:
			if users != nil {
				out = append(out, Detail{Space: r.space.Path, Instance: r.instance, Users: users, Logic: r.LogicStatus()})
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

// Ban is one active ban (wsd.toml bans are not listed).
type Ban = modstate.Ban

// Bans lists the active bans, newest first.
func (m *Manager) Bans() []Ban { return m.opt.Mod.Bans() }

// Mod is the moderation state (bans, granted roles, mutes).
func (m *Manager) Mod() *modstate.State { return m.opt.Mod }

// Rooms lists the open rooms.
func (m *Manager) Rooms() []Stats {
	m.mu.Lock()
	defer m.mu.Unlock()
	var out []Stats
	for _, list := range m.rooms {
		for _, r := range list {
			out = append(out, Stats{Space: r.space.Path, Instance: r.instance, Users: r.seats})
		}
	}
	return out
}

// ShutdownMessage is the line everyone gets when wsd is stopping.
const ShutdownMessage = "Restarting, back in a moment"

// ShutdownGrace is how long Shutdown leaves the message up before the
// kicks. Docker and most hosts kill a container 10 s after SIGTERM, and
// saved data is written after the rooms stop, so it stays well under that.
const ShutdownGrace = 5 * time.Second

// Broadcast sends text as a server chat line to every open room of space
// ("" for every room) and returns how many rooms got it. The text is
// cleaned and cut to MaxChatRunes.
func (m *Manager) Broadcast(space, text string) int {
	text = strings.TrimSpace(textclean.Clean(text, false))
	if r := []rune(text); len(r) > MaxChatRunes {
		text = string(r[:MaxChatRunes])
	}
	if text == "" {
		return 0
	}
	m.mu.Lock()
	rooms := m.allLocked()
	m.mu.Unlock()
	n := 0
	for _, r := range rooms {
		if (space == "" || r.space.Path == space) && r.post(event{kind: evBroadcast, text: text}) {
			n++
		}
	}
	return n
}

// Shutdown tells everyone wsd is restarting, waits until they have left
// or grace has passed, then closes (kicks with ServerShutdown, writes the
// saved data). wsd's SIGTERM path.
func (m *Manager) Shutdown(grace time.Duration) {
	if m.Broadcast("", ShutdownMessage) > 0 {
		end := time.Now().Add(grace)
		for time.Now().Before(end) && m.seated() > 0 {
			time.Sleep(100 * time.Millisecond)
		}
	}
	m.Close()
}

func (m *Manager) seated() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	n := 0
	for _, list := range m.rooms {
		for _, r := range list {
			n += r.seats
		}
	}
	return n
}

// Close kicks everyone with ServerShutdown, waits for the rooms to stop and
// closes the saved data store.
func (m *Manager) Close() {
	m.mu.Lock()
	if !m.closed {
		m.closed = true
		close(m.stop)
	}
	m.mu.Unlock()
	m.wg.Wait()
	// Every room has left its players and written its space's data; this
	// writes the rest and closes the store (wsd's SIGTERM path).
	if m.opt.Saved != nil {
		if err := m.opt.Saved.Close(); err != nil {
			m.log.Error("saved data not written at shutdown", "err", err)
		}
	}
}

// Banned reports whether key is banned now.
func (m *Manager) Banned(key string) bool {
	_, ok := m.opt.Mod.Banned(key)
	return ok
}

// BannedAddr reports whether a client address is banned now.
func (m *Manager) BannedAddr(addr string) bool {
	_, ok := m.opt.Mod.BannedAddr(addr)
	return ok
}

// Ban keeps key out of every room for d (0: no end) and kicks it from the
// rooms it is in. With address, the address key last joined from is banned
// for as long (a new key costs nothing; an address can be shared by a whole
// network, so it is the admin's choice). by is who banned ("admin" or a
// key). With a store the ban outlasts a restart; the error says when it
// applies but could not be saved.
func (m *Manager) Ban(key string, d time.Duration, address bool, reason, by string) (Ban, error) {
	b := Ban{Key: key, Reason: reason, By: by, At: m.now()}
	if d > 0 {
		b.Until = b.At.Add(d)
	}
	m.mu.Lock()
	if address {
		b.Address = m.lastAddr[key]
	}
	rooms := m.allLocked()
	m.mu.Unlock()
	err := m.opt.Mod.Ban(b)
	if errors.Is(err, modstate.ErrFull) || errors.Is(err, modstate.ErrEmptyKey) {
		return Ban{}, err
	}
	for _, r := range rooms {
		r.post(event{kind: evKick, key: key, reason: wsproto.KickReasonBanned})
	}
	return b, err
}

// Unban lifts a ban, and the address ban made with it.
func (m *Manager) Unban(key string) error {
	_, err := m.opt.Mod.Unban(key)
	return err
}

// LogicDebug returns the logic of one room instance; false when there is
// no such room.
func (m *Manager) LogicDebug(space string, instance uint16) (LogicDebug, bool) {
	m.mu.Lock()
	var target *Room
	for _, r := range m.rooms[space] {
		if r.instance == instance {
			target = r
		}
	}
	m.mu.Unlock()
	if target == nil {
		return LogicDebug{}, false
	}
	ch := make(chan LogicDebug, 1)
	if !target.post(event{kind: evDebug, debug: ch}) {
		return LogicDebug{}, false
	}
	select {
	case d := <-ch:
		return d, true
	case <-target.exited:
		return LogicDebug{}, false
	}
}

// Kick removes user id from one room instance of a space.
func (m *Manager) Kick(space string, instance uint16, id uint32) {
	m.mu.Lock()
	var target *Room
	for _, r := range m.rooms[space] {
		if r.instance == instance {
			target = r
		}
	}
	m.mu.Unlock()
	if target != nil {
		target.post(event{kind: evKick, target: id, reason: wsproto.KickReasonKicked})
	}
}

func (m *Manager) allLocked() []*Room {
	var out []*Room
	for _, list := range m.rooms {
		out = append(out, list...)
	}
	return out
}

// StallAfter is how long a room may go without a tick before the health
// check calls it stuck.
const StallAfter = 5 * time.Second

// Stalled lists the open rooms ("/plaza#1") that have not ticked for
// StallAfter: a room goroutine stuck in a rule or a lock.
func (m *Manager) Stalled() []string {
	m.mu.Lock()
	rooms := m.allLocked()
	m.mu.Unlock()
	now := m.now()
	out := []string{}
	for _, r := range rooms {
		if now.Sub(time.Unix(0, r.lastTick.Load())) > StallAfter {
			out = append(out, r.space.Path+"#"+strconv.Itoa(int(r.instance)))
		}
	}
	sort.Strings(out)
	return out
}

// tickRing keeps how long the last TickSamples ticks took, all rooms.
type tickRing struct {
	mu   sync.Mutex
	d    [TickSamples]time.Duration
	n, i int
}

// TickSamples is how many recent ticks the tick time percentiles cover.
const TickSamples = 2048

func (t *tickRing) add(d time.Duration) {
	t.mu.Lock()
	t.d[t.i] = d
	t.i = (t.i + 1) % TickSamples
	t.n = min(t.n+1, TickSamples)
	t.mu.Unlock()
}

// TickTimes returns the median and 95th percentile of the recent room
// ticks (zero before any).
func (m *Manager) TickTimes() (p50, p95 time.Duration) {
	t := &m.tickTimes
	t.mu.Lock()
	list := append([]time.Duration(nil), t.d[:t.n]...)
	t.mu.Unlock()
	if len(list) == 0 {
		return 0, 0
	}
	sort.Slice(list, func(i, j int) bool { return list[i] < list[j] })
	return list[len(list)/2], list[(len(list)*95)/100]
}

// LogicErrors counts the logic errors logged since start, all rooms.
func (m *Manager) LogicErrors() uint64 { return m.logicErrors.Load() }

// Counters returns the room ticks run and snapshot bytes queued since start,
// for the load test and the admin page.
func (m *Manager) Counters() (ticks, snapshotBytes uint64) {
	return m.ticks.Load(), m.sent.Load()
}

// Players counts the people in the rooms of space now.
func (m *Manager) Players(space string) int {
	m.mu.Lock()
	defer m.mu.Unlock()
	n := 0
	for _, r := range m.rooms[space] {
		n += r.seats
	}
	return n
}
