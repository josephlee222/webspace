package store

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"time"

	bolt "go.etcd.io/bbolt"
)

// bucket holds every key; the saved package puts its own prefixes in keys.
var bucket = []byte("wsd")

// LockWait is how long Open waits for another wsd to let go of the file.
const LockWait = 2 * time.Second

// ErrLocked is returned by Open when another process has the file open.
var ErrLocked = errors.New("store: the file is in use by another wsd")

// Bolt is the Store wsd uses: one bbolt file.
type Bolt struct {
	db *bolt.DB
}

// Open opens or creates the bbolt file at path (and its folder). readOnly
// opens an existing file without changing it; it still waits for a wsd that
// has the file open for writing.
func Open(path string, readOnly bool) (*Bolt, error) {
	if !readOnly {
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			return nil, fmt.Errorf("store: %w", err)
		}
	} else if _, err := os.Stat(path); err != nil {
		return nil, fmt.Errorf("store: %w", err)
	}
	db, err := bolt.Open(path, 0o600, &bolt.Options{Timeout: LockWait, ReadOnly: readOnly})
	if errors.Is(err, bolt.ErrTimeout) {
		return nil, ErrLocked
	}
	if err != nil {
		return nil, fmt.Errorf("store %s: %w", path, err)
	}
	if !readOnly {
		err = db.Update(func(tx *bolt.Tx) error {
			_, err := tx.CreateBucketIfNotExists(bucket)
			return err
		})
		if err != nil {
			db.Close()
			return nil, fmt.Errorf("store %s: %w", path, err)
		}
	}
	return &Bolt{db: db}, nil
}

// Path is the file's path.
func (s *Bolt) Path() string { return s.db.Path() }

func mapClosed(err error) error {
	if errors.Is(err, bolt.ErrDatabaseNotOpen) {
		return ErrClosed
	}
	return err
}

// Get implements Store.
func (s *Bolt) Get(key string) ([]byte, error) {
	if key == "" {
		return nil, ErrEmptyKey
	}
	var out []byte
	err := s.db.View(func(tx *bolt.Tx) error {
		if b := tx.Bucket(bucket); b != nil {
			if v := b.Get([]byte(key)); v != nil {
				out = append([]byte{}, v...)
			}
		}
		return nil
	})
	return out, mapClosed(err)
}

// Scan implements Store. fn runs inside a read transaction, so it must not
// write to the store.
func (s *Bolt) Scan(prefix string, fn func(key string, val []byte) error) error {
	p := []byte(prefix)
	err := s.db.View(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucket)
		if b == nil {
			return nil
		}
		c := b.Cursor()
		for k, v := c.Seek(p); k != nil && bytes.HasPrefix(k, p); k, v = c.Next() {
			if err := fn(string(k), v); err != nil {
				return err
			}
		}
		return nil
	})
	return mapClosed(err)
}

// Batch implements Store: one transaction, synced to disk before it returns.
func (s *Bolt) Batch(ops []Op) error {
	for _, op := range ops {
		if op.Key == "" {
			return ErrEmptyKey
		}
	}
	if len(ops) == 0 {
		return nil
	}
	err := s.db.Update(func(tx *bolt.Tx) error {
		b := tx.Bucket(bucket)
		for _, op := range ops {
			var err error
			if op.Value == nil {
				err = b.Delete([]byte(op.Key))
			} else {
				err = b.Put([]byte(op.Key), op.Value)
			}
			if err != nil {
				return err
			}
		}
		return nil
	})
	return mapClosed(err)
}

// Size implements Store: the file's size.
func (s *Bolt) Size() int64 {
	var n int64
	_ = s.db.View(func(tx *bolt.Tx) error {
		n = tx.Size()
		return nil
	})
	return n
}

// Backup implements Store: a hot copy of the file, taken in one read
// transaction, that bbolt (and Open) can open as it is.
func (s *Bolt) Backup(w io.Writer) error {
	return mapClosed(s.db.View(func(tx *bolt.Tx) error {
		_, err := tx.WriteTo(w)
		return err
	}))
}

// Close implements Store.
func (s *Bolt) Close() error { return s.db.Close() }
