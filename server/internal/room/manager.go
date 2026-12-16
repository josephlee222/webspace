package room

import (
	"log/slog"
	"sync"
	"time"

	flatbuffers "github.com/google/flatbuffers/go"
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
	return &Manager{log: log, opt: opt, now: time.Now, rooms: map[string][]*Room{}, stop: make(chan struct{})}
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

// Close kicks everyone with ServerShutdown and waits for the rooms to stop.
func (m *Manager) Close() {
	m.mu.Lock()
	if !m.closed {
		m.closed = true
		close(m.stop)
	}
	m.mu.Unlock()
	m.wg.Wait()
}
