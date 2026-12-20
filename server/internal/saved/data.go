package saved

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"sort"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/store"
)

// Data reads and changes saved data for people who run the server (the
// admin page's Saved data tab, wsd data): sizes, search, one value at a
// time, resets, export and import. Through a Registry it works while rooms
// run: a room variable edited here reaches open rooms like another room's
// change; players in a room and open spaces refuse resets.
type Data struct {
	reg *Registry   // nil: a store no wsd has open (wsd data)
	st  store.Store // nil until opened, with reg
}

// Data gives the registry's saved data.
func (r *Registry) Data() *Data { return &Data{reg: r} }

// NewData gives a store's saved data with no rooms running.
func NewData(st store.Store) *Data { return &Data{st: st} }

// ErrInUse refuses a change to a player who is in a room, or to an open
// space.
var ErrInUse = errors.New("in use: someone is in a room of this space")

// ErrNothingSaved: no space has saved anything yet, so there is no store.
var ErrNothingSaved = errors.New("nothing is saved yet")

// ErrNoPlayer: the space has no saved player with that key id.
var ErrNoPlayer = errors.New("no saved player")

// ErrBadValue refuses an edit of the wrong kind or an unreadable value.
var ErrBadValue = errors.New("bad value")

func (d *Data) store() (store.Store, error) {
	if d.st != nil {
		return d.st, nil
	}
	return d.reg.Store()
}

// peek is the store for reads: nil (and no error) while nothing was ever
// saved, so looking at the admin page does not create the file.
func (d *Data) peek() (store.Store, error) {
	if d.st != nil {
		return d.st, nil
	}
	d.reg.mu.Lock()
	open := d.reg.st != nil
	d.reg.mu.Unlock()
	if !open && d.reg.cfg.Path != "" {
		if _, err := os.Stat(d.reg.cfg.Path); errors.Is(err, fs.ErrNotExist) {
			return nil, nil
		}
	}
	return d.reg.Store()
}

// Info is the state of the store, for the admin page.
type Info struct {
	Path       string `json:"path,omitempty"`
	Bytes      int64  `json:"bytes"`
	BackupDir  string `json:"backup_dir,omitempty"`
	LastBackup string `json:"last_backup,omitempty"` // RFC 3339, UTC
	Error      string `json:"error,omitempty"`
}

// Info reports where the store is, its size and the newest backup.
func (d *Data) Info() Info {
	var in Info
	if d.reg != nil {
		in.Path, in.BackupDir = d.reg.cfg.Path, d.reg.cfg.BackupDir
		if in.BackupDir != "" {
			if list := backups(in.BackupDir); len(list) > 0 {
				t, _ := backupTime(list[len(list)-1])
				in.LastBackup = t.Format(time.RFC3339)
			}
		}
	}
	st, err := d.peek()
	if err != nil {
		in.Error = err.Error()
	} else if st != nil {
		in.Bytes = st.Size()
	}
	return in
}

// hub is the open hub of a space, or nil.
func (d *Data) hub(space string) *Hub {
	if d.reg == nil {
		return nil
	}
	d.reg.mu.Lock()
	defer d.reg.mu.Unlock()
	return d.reg.hubs[space]
}

// flush writes pending changes so reads see them.
func (d *Data) flush() error {
	if d.reg == nil {
		return nil
	}
	return d.reg.Flush()
}

// SpaceUsage is one space's saved data.
type SpaceUsage struct {
	Space   string `json:"space"`
	Bytes   int64  `json:"bytes"`
	Players int    `json:"players"`
	Room    int    `json:"room"`   // saved room variables
	Timers  int    `json:"timers"` // saved timers with running keys
	// Canvases saved and slots (copies of builds), 0.4.0 M20.12.
	Canvases int  `json:"canvases"`
	Slots    int  `json:"slots"`
	Open     bool `json:"open"` // a room of the space is open
}

// Spaces lists every space with saved data, by path.
func (d *Data) Spaces() ([]SpaceUsage, error) {
	if err := d.flush(); err != nil {
		return nil, err
	}
	st, err := d.peek()
	if err != nil || st == nil {
		return []SpaceUsage{}, err
	}
	by := map[string]*SpaceUsage{}
	err = st.Scan("", func(k string, v []byte) error {
		kind, rest, ok := strings.Cut(k, "\x00")
		if !ok || (kind != "r" && kind != "p" && kind != "t" && kind != "c" && kind != "s") {
			return nil // other kinds share the file (modstate's "m")
		}
		space, _, ok := strings.Cut(rest, "\x00")
		if !ok {
			return nil
		}
		u := by[space]
		if u == nil {
			u = &SpaceUsage{Space: space}
			by[space] = u
		}
		u.Bytes += int64(len(k) + len(v))
		switch kind {
		case "r":
			u.Room++
		case "p":
			u.Players++
		case "t":
			u.Timers++
		case "c":
			u.Canvases++
		default:
			u.Slots++
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	out := make([]SpaceUsage, 0, len(by))
	for _, u := range by {
		u.Open = d.hub(u.Space) != nil
		out = append(out, *u)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Space < out[j].Space })
	return out, nil
}

// PlayerSummary is one saved player, for search results.
type PlayerSummary struct {
	Key    string    `json:"key"` // logic.KeyID
	Name   string    `json:"name"`
	Seen   time.Time `json:"seen"`
	Bytes  int       `json:"bytes"`
	Online bool      `json:"online"`
}

// MaxResults bounds a player search.
const MaxResults = 100

// Players finds a space's players whose name contains q (any case) or
// whose key starts with it; "" lists the most recent. At most MaxResults,
// most recently seen first.
func (d *Data) Players(space, q string) ([]PlayerSummary, error) {
	if err := d.flush(); err != nil {
		return nil, err
	}
	st, err := d.peek()
	if err != nil || st == nil {
		return []PlayerSummary{}, err
	}
	q = strings.ToLower(strings.TrimSpace(q))
	prefix := PlayerPrefix(space)
	out := []PlayerSummary{}
	err = st.Scan(prefix, func(k string, v []byte) error {
		key := strings.TrimPrefix(k, prefix)
		var doc PlayerDoc
		if json.Unmarshal(v, &doc) != nil {
			doc.Name = "(unreadable)"
		}
		if q != "" && !strings.Contains(strings.ToLower(doc.Name), q) && !strings.HasPrefix(key, q) {
			return nil
		}
		out = append(out, PlayerSummary{Key: key, Name: doc.Name, Seen: time.Unix(doc.Seen, 0).UTC(), Bytes: len(k) + len(v)})
		return nil
	})
	if err != nil {
		return nil, err
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Seen.After(out[j].Seen) })
	if len(out) > MaxResults {
		out = out[:MaxResults]
	}
	if h := d.hub(space); h != nil {
		h.mu.Lock()
		for i := range out {
			if rec := h.players[out[i].Key]; rec != nil && rec.online > 0 {
				out[i].Online = true
			}
		}
		h.mu.Unlock()
	}
	return out, nil
}

// Values returns a space's saved room variables (key "") or one player's
// saved variables, as JSON by name.
func (d *Data) Values(space, key string) (map[string]json.RawMessage, error) {
	if err := d.flush(); err != nil {
		return nil, err
	}
	st, err := d.peek()
	if err != nil {
		return nil, err
	}
	out := map[string]json.RawMessage{}
	if st == nil {
		if key != "" {
			return nil, fmt.Errorf("%w %q in %s", ErrNoPlayer, key, space)
		}
		d.addDefaults(space, false, out)
		return out, nil
	}
	if key == "" {
		err = st.Scan(RoomPrefix(space), func(k string, v []byte) error {
			out[strings.TrimPrefix(k, RoomPrefix(space))] = append(json.RawMessage{}, v...)
			return nil
		})
		d.addDefaults(space, false, out)
		return out, err
	}
	raw, err := st.Get(playerKey(space, key))
	if err != nil {
		return nil, err
	}
	if raw == nil {
		return nil, fmt.Errorf("%w %q in %s", ErrNoPlayer, key, space)
	}
	var doc PlayerDoc
	if err := json.Unmarshal(raw, &doc); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrBadValue, err)
	}
	for n, v := range doc.Vars {
		out[n] = v
	}
	d.addDefaults(space, true, out)
	return out, nil
}

// addDefaults adds the start values of saved variables an open space has
// not stored yet, so they can be seen and edited too.
func (d *Data) addDefaults(space string, player bool, out map[string]json.RawMessage) {
	h := d.hub(space)
	if h == nil {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if len(h.links) == 0 {
		return
	}
	defs := h.links[0].room
	if player {
		defs = h.links[0].player
	}
	for n, def := range defs {
		if _, ok := out[n]; !ok {
			out[n] = encode(def.Init)
		}
	}
}

// Set changes one saved value: a room variable (key "") or a player's. The
// new value must be the same kind as the stored one. A room variable of an
// open space changes in its rooms too (and fires var.changed there); a
// player in a room refuses with ErrInUse.
func (d *Data) Set(space, key, name string, raw json.RawMessage) error {
	v, err := Decode(raw)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrBadValue, err)
	}
	cur, err := d.Values(space, key)
	if err != nil {
		return err
	}
	old, ok := cur[name]
	if !ok {
		return fmt.Errorf("%w: %q is not saved here", ErrBadValue, name)
	}
	ov, err := Decode(old)
	if err == nil && ov.Kind() != v.Kind() {
		return fmt.Errorf("%w: %q holds a %s, not a %s", ErrBadValue, name, ov.Kind(), v.Kind())
	}
	if h := d.hub(space); h != nil {
		h.mu.Lock()
		defer h.mu.Unlock()
		if key == "" {
			rv := h.room[name]
			oldSize := 0
			if rv != nil {
				oldSize = len(name) + rv.v.Size()
			}
			newBytes := h.roomBytes - oldSize + len(name) + v.Size()
			if newBytes > logic.MaxSavedRoomBytes {
				return ErrRoomFull
			}
			h.roomBytes = newBytes
			if rv == nil {
				rv = &roomVal{}
				h.room[name] = rv
			}
			h.seq++
			rv.v, rv.seq, rv.from = v, h.seq, nil // every room takes it
			h.dirtyRoom[name] = true
			return nil
		}
		if rec := h.players[key]; rec != nil {
			if rec.online > 0 {
				return ErrInUse
			}
			rec.vals[name] = v
			h.dirtyPlayers[key] = true
			return nil
		}
	}
	st, err := d.store()
	if err != nil {
		return err
	}
	if key == "" {
		return st.Batch([]store.Op{store.Put(roomKey(space, name), encode(v))})
	}
	rawDoc, err := st.Get(playerKey(space, key))
	if err != nil {
		return err
	}
	var doc PlayerDoc
	if err := json.Unmarshal(rawDoc, &doc); err != nil {
		return fmt.Errorf("%w: %v", ErrBadValue, err)
	}
	if doc.Vars == nil {
		doc.Vars = map[string]json.RawMessage{}
	}
	doc.Vars[name] = encode(v)
	b, _ := json.Marshal(doc)
	return st.Batch([]store.Op{store.Put(playerKey(space, key), b)})
}

// ResetPlayer deletes one player's saved data (they start over on their
// next visit). A player in a room refuses with ErrInUse.
func (d *Data) ResetPlayer(space, key string) error {
	if h := d.hub(space); h != nil {
		h.mu.Lock()
		if rec := h.players[key]; rec != nil {
			if rec.online > 0 {
				h.mu.Unlock()
				return ErrInUse
			}
			delete(h.players, key)
			delete(h.dirtyPlayers, key)
			if rec.stored > 0 {
				h.count--
				h.bytes -= int64(rec.stored)
			}
		}
		h.mu.Unlock()
	}
	st, err := d.store()
	if err != nil {
		return err
	}
	return st.Batch([]store.Op{store.Delete(playerKey(space, key))})
}

// ResetSpace deletes everything a space saved. An open space refuses with
// ErrInUse: its rooms hold the values.
func (d *Data) ResetSpace(space string) error {
	if d.hub(space) != nil {
		return ErrInUse
	}
	st, err := d.store()
	if err != nil {
		return err
	}
	var ops []store.Op
	for _, prefix := range []string{RoomPrefix(space), PlayerPrefix(space), TimerPrefix(space), CanvasPrefix(space),
		SlotPrefix(space)} {
		err := st.Scan(prefix, func(k string, _ []byte) error {
			ops = append(ops, store.Delete(k))
			return nil
		})
		if err != nil {
			return err
		}
	}
	return st.Batch(ops)
}

// ExportFormat is the format of an export file.
const ExportFormat = "webspace-saved/1"

// Export is a space's saved data as a file.
type Export struct {
	Format  string                      `json:"format"`
	Space   string                      `json:"space"`
	Room    map[string]json.RawMessage  `json:"room"`
	Timers  map[string]map[string]int64 `json:"timers,omitempty"`
	Players map[string]PlayerDoc        `json:"players"`
}

// Export writes a space's saved data as JSON.
func (d *Data) Export(space string, w io.Writer) error {
	if err := d.flush(); err != nil {
		return err
	}
	st, err := d.peek()
	if err != nil {
		return err
	}
	if st == nil {
		st = store.NewMemory() // nothing saved yet: an empty export
	}
	ex := Export{Format: ExportFormat, Space: space, Room: map[string]json.RawMessage{},
		Timers: map[string]map[string]int64{}, Players: map[string]PlayerDoc{}}
	err = st.Scan(RoomPrefix(space), func(k string, v []byte) error {
		ex.Room[strings.TrimPrefix(k, RoomPrefix(space))] = append(json.RawMessage{}, v...)
		return nil
	})
	if err == nil {
		err = st.Scan(TimerPrefix(space), func(k string, v []byte) error {
			var m map[string]int64
			if json.Unmarshal(v, &m) == nil {
				ex.Timers[strings.TrimPrefix(k, TimerPrefix(space))] = m
			}
			return nil
		})
	}
	if err == nil {
		err = st.Scan(PlayerPrefix(space), func(k string, v []byte) error {
			var doc PlayerDoc
			if json.Unmarshal(v, &doc) == nil {
				ex.Players[strings.TrimPrefix(k, PlayerPrefix(space))] = doc
			}
			return nil
		})
	}
	if err != nil {
		return err
	}
	enc := json.NewEncoder(w)
	enc.SetIndent("", " ")
	return enc.Encode(ex)
}

// Import reads an export into a space (its own or another path): values
// replace the ones with the same names and keys; with replace, everything
// the space saved goes first. An open space refuses with ErrInUse.
func (d *Data) Import(space string, r io.Reader, replace bool) (players int, err error) {
	if d.hub(space) != nil {
		return 0, ErrInUse
	}
	var ex Export
	dec := json.NewDecoder(r)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&ex); err != nil {
		return 0, fmt.Errorf("%w: %v", ErrBadValue, err)
	}
	if ex.Format != ExportFormat {
		return 0, fmt.Errorf("%w: format is %q, want %q", ErrBadValue, ex.Format, ExportFormat)
	}
	var ops []store.Op
	if replace {
		st, err := d.store()
		if err != nil {
			return 0, err
		}
		for _, prefix := range []string{RoomPrefix(space), PlayerPrefix(space), TimerPrefix(space)} {
			err := st.Scan(prefix, func(k string, _ []byte) error {
				ops = append(ops, store.Delete(k))
				return nil
			})
			if err != nil {
				return 0, err
			}
		}
	}
	for n, raw := range ex.Room {
		if _, err := Decode(raw); err != nil || !validName(n) {
			return 0, fmt.Errorf("%w: room.%s", ErrBadValue, n)
		}
		ops = append(ops, store.Put(roomKey(space, n), raw))
	}
	for n, m := range ex.Timers {
		if !validName(n) {
			return 0, fmt.Errorf("%w: timers.%s", ErrBadValue, n)
		}
		b, _ := json.Marshal(m)
		ops = append(ops, store.Put(timerKey(space, n), b))
	}
	for key, doc := range ex.Players {
		if key == "" || strings.ContainsRune(key, 0) {
			return 0, fmt.Errorf("%w: a player key is empty", ErrBadValue)
		}
		size := 0
		for n, raw := range doc.Vars {
			v, err := Decode(raw)
			if err != nil || !validName(n) {
				return 0, fmt.Errorf("%w: players.%s.%s", ErrBadValue, key, n)
			}
			size += len(n) + v.Size()
		}
		if size > logic.MaxSavedPlayerBytes {
			return 0, fmt.Errorf("%w: players.%s: %v", ErrBadValue, key, ErrPlayerFull)
		}
		if doc.Vars == nil {
			doc.Vars = map[string]json.RawMessage{}
		}
		b, _ := json.Marshal(doc)
		ops = append(ops, store.Put(playerKey(space, key), b))
	}
	st, err := d.store()
	if err != nil {
		return 0, err
	}
	return len(ex.Players), st.Batch(ops)
}

func validName(n string) bool {
	return n != "" && len(n) <= 64 && !strings.ContainsAny(n, "\x00")
}

// Backup writes a copy of the whole store, as a store file.
func (d *Data) Backup(w io.Writer) error {
	if err := d.flush(); err != nil {
		return err
	}
	st, err := d.peek()
	if err != nil {
		return err
	}
	if st == nil {
		return ErrNothingSaved
	}
	return st.Backup(w)
}
