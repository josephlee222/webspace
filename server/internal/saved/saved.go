// Package saved keeps the saved variables of space logic (v0.3 M14) in
// the server's store: room variables shared by every instance of a space,
// and player variables by the player's key.
//
// A Registry owns the store (opened on first use, so a server whose spaces
// save nothing never creates a file) and one Hub per space path that some
// room has open. Each room's engine talks to its hub through a Link, the
// logic.Saved the engine is given. Changes stay in memory and are written
// behind: every FlushEvery in one transaction, soon after a player leaves,
// when a space's last room closes, and on Close (wsd's shutdown).
//
// Keys in the store:
//
//	r\x00<space path>\x00<variable>  a room variable's value (JSON)
//	p\x00<space path>\x00<key id>    a player: {"name","seen","vars":{...}}
//	t\x00<space path>\x00<timer>     a saved timer's running keys: {"<key>": end Unix ms}
//
// A key id is logic.KeyID of the player's key.
package saved

import (
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"sync"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
	"github.com/josephlee222/webspace/server/internal/store"
)

// Timing of writes and of the prune of players who stay away.
const (
	FlushEvery   = 2 * time.Second
	PruneEvery   = 24 * time.Hour
	retryOpen    = time.Minute
	DefaultMaxMB = 16
)

// Errors a rule sees when a saved value is refused.
var (
	ErrPlayerFull = fmt.Errorf("saved data of one player is limited to %d bytes", logic.MaxSavedPlayerBytes)
	ErrRoomFull   = fmt.Errorf("saved room variables are limited to %d bytes", logic.MaxSavedRoomBytes)
	ErrSpaceFull  = errors.New("this space's saved data is full (max_mb in wsd.toml [store])")
)

// Config sets up a Registry.
type Config struct {
	// Path is the store file, opened when a space first needs it.
	Path string
	// MaxMB caps one space's saved data; default DefaultMaxMB.
	MaxMB int
	Log   *slog.Logger
	// Open replaces opening Path (tests: a shared store.Memory).
	Open func() (store.Store, error)
	// Now replaces time.Now (tests).
	Now func() time.Time
	// NoLoop leaves writing to Flush calls (tests).
	NoLoop bool
	// BackupDir, when set, gets a copy of the store every BackupEvery
	// (default a day); the newest BackupKeep (default 14) are kept.
	BackupDir   string
	BackupEvery time.Duration
	BackupKeep  int
}

// Registry hands out hubs and writes their changes.
type Registry struct {
	cfg Config
	log *slog.Logger

	mu         sync.Mutex
	st         store.Store
	openErr    error
	openedAt   time.Time
	hubs       map[string]*Hub
	closed     bool
	lastBackup time.Time

	flushMu sync.Mutex // one flush at a time
	kick    chan struct{}
	stop    chan struct{}
	done    chan struct{}
}

// New makes a Registry and starts its writer.
func New(cfg Config) *Registry {
	if cfg.MaxMB <= 0 {
		cfg.MaxMB = DefaultMaxMB
	}
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	if cfg.BackupEvery <= 0 {
		cfg.BackupEvery = DefaultBackupEvery
	}
	if cfg.BackupKeep <= 0 {
		cfg.BackupKeep = DefaultBackupKeep
	}
	if cfg.Log == nil {
		cfg.Log = slog.New(slog.DiscardHandler)
	}
	if cfg.Open == nil {
		path := cfg.Path
		cfg.Open = func() (store.Store, error) { return store.Open(path, false) }
	}
	r := &Registry{cfg: cfg, log: cfg.Log, hubs: map[string]*Hub{},
		kick: make(chan struct{}, 1), stop: make(chan struct{}), done: make(chan struct{})}
	if cfg.NoLoop {
		close(r.done)
	} else {
		go r.loop()
	}
	return r
}

// Store opens the store if it is not open yet.
func (r *Registry) Store() (store.Store, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.storeLocked()
}

// OpenError is why the store last failed to open, nil when it is open or
// has not been needed yet (health checks: asking does not create the file).
func (r *Registry) OpenError() error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.closed {
		return store.ErrClosed
	}
	if r.st != nil {
		return nil
	}
	return r.openErr
}

func (r *Registry) storeLocked() (store.Store, error) {
	if r.closed {
		return nil, store.ErrClosed
	}
	if r.st != nil {
		return r.st, nil
	}
	now := r.cfg.Now()
	if r.openErr != nil && now.Sub(r.openedAt) < retryOpen {
		return nil, r.openErr
	}
	r.openedAt = now
	st, err := r.cfg.Open()
	if err != nil {
		r.openErr = err
		r.log.Error("saved data off: cannot open the store", "path", r.cfg.Path, "err", err)
		return nil, err
	}
	r.st, r.openErr = st, nil
	r.log.Info("saved data store open", "path", r.cfg.Path)
	return st, nil
}

// Attach links a room of the space at spacePath, running p, to the space's
// hub. It returns nil and no error when p saves nothing. The room calls
// Close on the link when it closes.
func (r *Registry) Attach(spacePath string, p *logic.Program) (*Link, error) {
	if p == nil || !p.HasSaved() {
		return nil, nil
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	st, err := r.storeLocked()
	if err != nil {
		return nil, err
	}
	h := r.hubs[spacePath]
	if h == nil {
		h = &Hub{reg: r, st: st, path: spacePath, room: map[string]*roomVal{}, players: map[string]*playerRec{},
			timers: map[string]map[string]*timerVal{}, dirtyTimers: map[string]bool{}, ranks: map[string]rankCache{},
			timerBytes: map[string]int{},
			dirtyRoom:  map[string]bool{}, dirtyPlayers: map[string]bool{}, renamedRoom: map[string]int{},
			keepDays: p.SavedKeepDays(), renames: p.SavedRenames()}
		if err := h.open(p); err != nil {
			return nil, err
		}
		r.hubs[spacePath] = h
	}
	h.refs++
	return newLink(h, p), nil
}

// detach drops a link; the hub of a space with no open room is written and
// forgotten (under r.mu, so a room opening meanwhile reads what was written).
func (r *Registry) detach(h *Hub) {
	r.mu.Lock()
	defer r.mu.Unlock()
	h.refs--
	if h.refs > 0 || r.hubs[h.path] != h {
		return
	}
	if err := r.write([]*Hub{h}); err != nil {
		r.log.Error("saved data not written", "space", h.path, "err", err)
	}
	delete(r.hubs, h.path)
}

// Flush writes every hub's changes now, in one transaction.
func (r *Registry) Flush() error {
	r.mu.Lock()
	hubs := make([]*Hub, 0, len(r.hubs))
	for _, h := range r.hubs {
		hubs = append(hubs, h)
	}
	r.mu.Unlock()
	return r.write(hubs)
}

func (r *Registry) write(hubs []*Hub) error {
	r.flushMu.Lock()
	defer r.flushMu.Unlock()
	var ops []store.Op
	var done []func(ok bool)
	for _, h := range hubs {
		o, d := h.collect()
		ops = append(ops, o...)
		if d != nil {
			done = append(done, d)
		}
	}
	if len(ops) == 0 {
		return nil
	}
	err := hubs[0].st.Batch(ops)
	for _, d := range done {
		d(err == nil)
	}
	return err
}

// Prune deletes players unseen for their space's saved_keep_days, in every
// open space.
func (r *Registry) Prune() {
	r.mu.Lock()
	hubs := make([]*Hub, 0, len(r.hubs))
	for _, h := range r.hubs {
		hubs = append(hubs, h)
	}
	r.mu.Unlock()
	for _, h := range hubs {
		h.prune()
	}
}

// Close writes what is left and closes the store. wsd calls it on
// shutdown, after the rooms stopped.
func (r *Registry) Close() error {
	r.mu.Lock()
	if r.closed {
		r.mu.Unlock()
		return nil
	}
	r.mu.Unlock()
	select {
	case <-r.stop:
	default:
		close(r.stop)
	}
	<-r.done
	err := r.Flush()
	r.mu.Lock()
	r.closed = true
	st := r.st
	r.st = nil
	r.hubs = map[string]*Hub{}
	r.mu.Unlock()
	if st != nil {
		if cerr := st.Close(); err == nil {
			err = cerr
		}
	}
	return err
}

// soon asks the writer to write without waiting for its next turn.
func (r *Registry) soon() {
	select {
	case r.kick <- struct{}{}:
	default:
	}
}

func (r *Registry) loop() {
	defer close(r.done)
	t := time.NewTicker(FlushEvery)
	defer t.Stop()
	for {
		select {
		case <-r.stop:
			return
		case <-t.C:
		case <-r.kick:
		}
		if err := r.Flush(); err != nil {
			r.log.Error("saved data not written; trying again", "err", err)
		}
		r.Prune()
		r.backupIfDue()
	}
}

// ---- values in the store ----

func roomKey(space, name string) string  { return "r\x00" + space + "\x00" + name }
func timerKey(space, name string) string { return "t\x00" + space + "\x00" + name }

// TimerPrefix is the store prefix of a space's saved timers.
func TimerPrefix(space string) string    { return "t\x00" + space + "\x00" }
func playerKey(space, key string) string { return "p\x00" + space + "\x00" + key }

// RoomPrefix and PlayerPrefix are the store prefixes of a space's data.
func RoomPrefix(space string) string   { return "r\x00" + space + "\x00" }
func PlayerPrefix(space string) string { return "p\x00" + space + "\x00" }

// PlayerDoc is a player's record in the store.
type PlayerDoc struct {
	Name string                     `json:"name"`
	Seen int64                      `json:"seen"` // unix seconds of the last visit
	Vars map[string]json.RawMessage `json:"vars"`
}

func encode(v expr.Value) []byte {
	b, err := v.MarshalJSON()
	if err != nil {
		return []byte("null")
	}
	return b
}

// Decode reads a stored value.
func Decode(raw []byte) (expr.Value, error) {
	var x any
	if err := json.Unmarshal(raw, &x); err != nil {
		return expr.Value{}, err
	}
	return expr.FromJSON(x, logic.SavedLimits)
}
