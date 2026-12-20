package saved

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/store"
)

func TestDataTools(t *testing.T) {
	st, c := store.NewMemory(), &clock{time.Unix(1_000_000, 0)}
	p := program(t, counter)
	r := newReg(st, c)
	rm := open(t, r, p)
	rm.e.Join(1, "keyA", "Ann")
	rm.press(t, 1)
	rm.e.Join(2, "keyB", "Bob")
	rm.e.Leave(2)
	d := r.Data()
	// Moderation entries share the file; they are not a space.
	if err := st.Batch([]store.Op{store.Put("m\x00b\x00someone", []byte(`{}`))}); err != nil {
		t.Fatal(err)
	}

	sp, err := d.Spaces()
	if err != nil || len(sp) != 1 || sp[0].Space != "/farm" || sp[0].Players != 2 || sp[0].Room != 1 || !sp[0].Open {
		t.Fatalf("spaces %+v %v", sp, err)
	}
	found, _ := d.Players("/farm", "an")
	if len(found) != 1 || found[0].Name != "Ann" || !found[0].Online || found[0].Key != logic.KeyID("keyA") {
		t.Fatalf("search an: %+v", found)
	}
	if found, _ = d.Players("/farm", logic.KeyID("keyB")[:4]); len(found) != 1 || found[0].Name != "Bob" {
		t.Fatalf("search by key: %+v", found)
	}
	vals, err := d.Values("/farm", logic.KeyID("keyA"))
	if err != nil || string(vals["coins"]) != "1" {
		t.Fatalf("Ann's values %v %v", vals, err)
	}

	// Room variables change in open rooms too.
	if err := d.Set("/farm", "", "count", json.RawMessage(`"ten"`)); !errors.Is(err, ErrBadValue) {
		t.Fatalf("wrong kind: %v", err)
	}
	if err := d.Set("/farm", "", "count", json.RawMessage(`10`)); err != nil {
		t.Fatal(err)
	}
	rm.e.Tick(time.Second)
	if got := roomVar(rm.e, "count"); got != "10" {
		t.Fatalf("open room's count = %s", got)
	}
	// Players in a room are theirs to change.
	if err := d.Set("/farm", logic.KeyID("keyA"), "coins", json.RawMessage(`5`)); err != ErrInUse {
		t.Fatalf("online player edit: %v", err)
	}
	if err := d.Set("/farm", logic.KeyID("keyB"), "coins", json.RawMessage(`7`)); err != nil {
		t.Fatal(err)
	}
	if err := d.ResetPlayer("/farm", logic.KeyID("keyA")); err != ErrInUse {
		t.Fatalf("online reset: %v", err)
	}
	if err := d.ResetSpace("/farm"); err != ErrInUse {
		t.Fatalf("open space reset: %v", err)
	}

	var ex bytes.Buffer
	if err := d.Export("/farm", &ex); err != nil {
		t.Fatal(err)
	}
	if n, err := d.Import("/copy", bytes.NewReader(ex.Bytes()), true); err != nil || n != 2 {
		t.Fatalf("import %d %v", n, err)
	}
	if vals, _ := d.Values("/copy", logic.KeyID("keyB")); string(vals["coins"]) != "7" {
		t.Fatalf("imported Bob %v", vals)
	}
	if _, err := d.Import("/farm", bytes.NewReader(ex.Bytes()), false); err != ErrInUse {
		t.Fatalf("import into an open space: %v", err)
	}
	if _, err := d.Import("/x", bytes.NewReader([]byte(`{"format":"nope"}`)), false); !errors.Is(err, ErrBadValue) {
		t.Fatalf("bad import: %v", err)
	}
	rm.e.Leave(1)
	rm.link.Close()
	if err := d.ResetPlayer("/farm", logic.KeyID("keyB")); err != nil {
		t.Fatal(err)
	}
	if err := d.ResetSpace("/copy"); err != nil {
		t.Fatal(err)
	}
	sp, _ = d.Spaces()
	if len(sp) != 1 || sp[0].Players != 1 || sp[0].Open {
		t.Fatalf("after resets %+v", sp)
	}
	r.Close()
}

func TestBackups(t *testing.T) {
	dir := t.TempDir()
	c := &clock{time.Date(2026, 3, 1, 0, 0, 0, 0, time.UTC)}
	st, err := store.Open(filepath.Join(t.TempDir(), "logic.db"), false)
	if err != nil {
		t.Fatal(err)
	}
	r := New(Config{NoLoop: true, Now: c.now, BackupDir: dir, BackupKeep: 3,
		Open: func() (store.Store, error) { return st, nil }})
	r.backupIfDue()
	if len(backups(dir)) != 0 {
		t.Fatal("backed up a store nobody opened")
	}
	rm := open(t, r, program(t, counter))
	rm.e.Join(1, "k", "K")
	rm.press(t, 1)
	for day := 0; day < 5; day++ {
		r.backupIfDue()
		r.backupIfDue() // not due again the same day
		c.t = c.t.Add(25 * time.Hour)
	}
	list := backups(dir)
	if len(list) != 3 || list[2] != BackupName(time.Date(2026, 3, 5, 4, 0, 0, 0, time.UTC)) {
		t.Fatalf("backups %v", list)
	}
	b, err := store.Open(filepath.Join(dir, list[2]), true)
	if err != nil {
		t.Fatal(err)
	}
	defer b.Close()
	if raw, _ := b.Get(roomKey("/farm", "count")); string(raw) != "1" {
		t.Fatalf("backup holds count %q", raw)
	}
	if _, err := os.Stat(filepath.Join(dir, ".tmp")); err == nil {
		t.Fatal("temp file left")
	}
	r.Close()
}

// Looking at saved data must not create the store file: a server whose
// spaces save nothing never has one.
func TestDataReadsDoNotCreateStore(t *testing.T) {
	path := filepath.Join(t.TempDir(), "logic.db")
	r := New(Config{Path: path, NoLoop: true})
	defer r.Close()
	d := r.Data()
	if sp, err := d.Spaces(); err != nil || len(sp) != 0 {
		t.Fatalf("spaces: %v %v", sp, err)
	}
	if pl, err := d.Players("/farm", ""); err != nil || len(pl) != 0 {
		t.Fatalf("players: %v %v", pl, err)
	}
	if _, err := d.Values("/farm", "nobody"); !errors.Is(err, ErrNoPlayer) {
		t.Fatalf("values of nobody: %v", err)
	}
	if err := d.Backup(io.Discard); !errors.Is(err, ErrNothingSaved) {
		t.Fatalf("backup: %v", err)
	}
	if in := d.Info(); in.Bytes != 0 || in.Error != "" || in.Path != path {
		t.Fatalf("info: %+v", in)
	}
	if _, err := os.Stat(path); !errors.Is(err, fs.ErrNotExist) {
		t.Fatalf("store file made by reads: %v", err)
	}
}
