// Package store keeps small values on disk for wsd: the saved data of space
// logic (v0.3 M14). Keys are strings, values are bytes, and every write is
// a batch that lands whole or not at all.
//
// Open gives the bbolt store (one file, safe against crashes: a batch is
// one transaction); NewMemory gives a store for tests. The saved package
// decides what the keys mean.
package store

import (
	"errors"
	"io"
	"sort"
	"strings"
	"sync"
)

// Op is one write in a batch: Value nil deletes Key.
type Op struct {
	Key   string
	Value []byte
}

// Put is an Op that stores value under key.
func Put(key string, value []byte) Op {
	if value == nil {
		value = []byte{}
	}
	return Op{Key: key, Value: value}
}

// Delete is an Op that removes key.
func Delete(key string) Op { return Op{Key: key} }

// Store is a key-value store. Methods are safe for concurrent use.
type Store interface {
	// Get returns the value under key, or nil and no error when there is none.
	Get(key string) ([]byte, error)
	// Scan calls fn for every key starting with prefix, in key order. fn
	// must not keep val past the call. Returning an error from fn stops the
	// scan with that error.
	Scan(prefix string, fn func(key string, val []byte) error) error
	// Batch applies ops in order, all or none.
	Batch(ops []Op) error
	// Size is the bytes the store takes on disk (or in memory).
	Size() int64
	// Backup writes a consistent copy of the store, in its file format, to
	// w while it stays in use.
	Backup(w io.Writer) error
	// Close releases the store. Calls after Close return ErrClosed.
	Close() error
}

// ErrClosed is returned after Close.
var ErrClosed = errors.New("store: closed")

// ErrEmptyKey is returned for an Op or Get with an empty key.
var ErrEmptyKey = errors.New("store: empty key")

// Memory is a Store in memory, for tests. Its Backup writes one
// "key\tvalue\n" line per entry (it has no file format).
type Memory struct {
	mu     sync.RWMutex
	m      map[string][]byte
	closed bool
	// Fail, when set, makes Batch return it (tests of write errors).
	Fail error
}

// NewMemory returns an empty Memory store.
func NewMemory() *Memory { return &Memory{m: map[string][]byte{}} }

// Get implements Store.
func (s *Memory) Get(key string) ([]byte, error) {
	if key == "" {
		return nil, ErrEmptyKey
	}
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.closed {
		return nil, ErrClosed
	}
	v, ok := s.m[key]
	if !ok {
		return nil, nil
	}
	return append([]byte{}, v...), nil
}

// Scan implements Store.
func (s *Memory) Scan(prefix string, fn func(key string, val []byte) error) error {
	s.mu.RLock()
	if s.closed {
		s.mu.RUnlock()
		return ErrClosed
	}
	keys := make([]string, 0, len(s.m))
	for k := range s.m {
		if strings.HasPrefix(k, prefix) {
			keys = append(keys, k)
		}
	}
	sort.Strings(keys)
	vals := make([][]byte, len(keys))
	for i, k := range keys {
		vals[i] = append([]byte{}, s.m[k]...)
	}
	s.mu.RUnlock()
	for i, k := range keys {
		if err := fn(k, vals[i]); err != nil {
			return err
		}
	}
	return nil
}

// Batch implements Store.
func (s *Memory) Batch(ops []Op) error {
	for _, op := range ops {
		if op.Key == "" {
			return ErrEmptyKey
		}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed {
		return ErrClosed
	}
	if s.Fail != nil {
		return s.Fail
	}
	for _, op := range ops {
		if op.Value == nil {
			delete(s.m, op.Key)
		} else {
			s.m[op.Key] = append([]byte{}, op.Value...)
		}
	}
	return nil
}

// Size implements Store: the bytes of every key and value.
func (s *Memory) Size() int64 {
	s.mu.RLock()
	defer s.mu.RUnlock()
	var n int64
	for k, v := range s.m {
		n += int64(len(k) + len(v))
	}
	return n
}

// Backup implements Store.
func (s *Memory) Backup(w io.Writer) error {
	return s.Scan("", func(k string, v []byte) error {
		_, err := io.WriteString(w, k+"\t"+string(v)+"\n")
		return err
	})
}

// Close implements Store.
func (s *Memory) Close() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.closed = true
	return nil
}
