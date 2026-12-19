package room

import (
	"log/slog"
	"sort"
	"sync"
	"sync/atomic"
	"time"

	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/proto/go/wsproto"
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
	bans   map[string]time.Time // key -> end (zero time: permanent)
	// Address bans made with a key ban, and the address each key last
	// joined from (bounded: cleared past MaxAddrs).
	addrBans map[string]addrBan
	lastAddr map[string]string

	ticks atomic.Uint64 // room ticks run, all rooms
	sent  atomic.Uint64 // snapshot bytes queued, all clients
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
	return &Manager{
		log: log, opt: opt, now: time.Now, rooms: map[string][]*Room{}, stop: make(chan struct{}),
		bans: map[string]time.Time{}, addrBans: map[string]addrBan{}, lastAddr: map[string]string{},
	}
}

// MaxAddrs bounds the remembered key -> address pairs.
const MaxAddrs = 65536

type addrBan struct {
	end time.Time // zero: until wsd restarts
	key string    // the key ban it came with
}

// Options returns the effective options.
func (m *Manager) Options() Options { return m.opt }

// Join seats c in an instance of sp with a free seat, opening a new
// instance when all are full, and returns once c's Welcome is queued.
func (m *Manager) Join(sp Space, c *Client) (*Room, error) {
	if sp.MaxUsers < 1 {
		sp.MaxUsers = 1
	}
	m.mu.Lock()
	if m.closed {
		m.mu.Unlock()
		return nil, ErrClosed
	}
	if m.bannedLocked(c.Key) || (c.Addr != "" && m.bannedAddrLocked(c.Addr)) {
		m.mu.Unlock()
		return nil, ErrBanned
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

// Ban is one active ban made at run time (wsd.toml bans are not listed).
type Ban struct {
	Key     string    `json:"key"`
	Until   time.Time `json:"until"`             // zero: until wsd restarts
	Address string    `json:"address,omitempty"` // also banned: the key's last client address
}

// Bans lists the active run-time bans, sorted by key.
func (m *Manager) Bans() []Ban {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]Ban, 0, len(m.bans))
	for k := range m.bans {
		if m.bannedLocked(k) {
			b := Ban{Key: k, Until: m.bans[k]}
			for a, ab := range m.addrBans {
				if ab.key == k && m.bannedAddrLocked(a) {
					b.Address = a
				}
			}
			out = append(out, b)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Key < out[j].Key })
	return out
}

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
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.bannedLocked(key)
}

func (m *Manager) bannedLocked(key string) bool {
	end, ok := m.bans[key]
	if !ok {
		return false
	}
	if !end.IsZero() && !m.now().Before(end) {
		delete(m.bans, key)
		return false
	}
	return true
}

// BannedAddr reports whether a client address is banned now.
func (m *Manager) BannedAddr(addr string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.bannedAddrLocked(addr)
}

func (m *Manager) bannedAddrLocked(addr string) bool {
	b, ok := m.addrBans[addr]
	if !ok {
		return false
	}
	if !b.end.IsZero() && !m.now().Before(b.end) {
		delete(m.addrBans, addr)
		return false
	}
	return true
}

// Ban keeps key out of every room for d (0: until wsd restarts or Unban)
// and kicks it from the rooms it is in. With address, the address key last
// joined from is banned for as long (a new key costs nothing; an address
// can be shared by a whole network, so it is the admin's choice). It
// returns that address, or "" when none was banned. Permanent bans belong
// in wsd.toml.
func (m *Manager) Ban(key string, d time.Duration, address bool) string {
	var end time.Time
	if d > 0 {
		end = m.now().Add(d)
	}
	m.mu.Lock()
	m.bans[key] = end
	addr := ""
	if address {
		if addr = m.lastAddr[key]; addr != "" {
			m.addrBans[addr] = addrBan{end: end, key: key}
		}
	}
	rooms := m.allLocked()
	m.mu.Unlock()
	for _, r := range rooms {
		r.post(event{kind: evKick, key: key, reason: wsproto.KickReasonBanned})
	}
	return addr
}

// Unban lifts a ban, and the address ban made with it.
func (m *Manager) Unban(key string) {
	m.mu.Lock()
	delete(m.bans, key)
	for a, b := range m.addrBans {
		if b.key == key {
			delete(m.addrBans, a)
		}
	}
	m.mu.Unlock()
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

// Counters returns the room ticks run and snapshot bytes queued since start,
// for the load test and the admin page.
func (m *Manager) Counters() (ticks, snapshotBytes uint64) {
	return m.ticks.Load(), m.sent.Load()
}
