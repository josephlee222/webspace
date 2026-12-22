package static

import (
	"bytes"
	"compress/gzip"
	"container/list"
	"io"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// Gzip for big space assets: scene.glb, set models, avatars and JSON shrink by
// a third to two thirds. Files are compressed once per version (size and
// modification time) and kept in a shared cache with a byte cap, so a busy
// space costs one compression, not one per visitor. A request with Range, or
// without Accept-Encoding: gzip, gets the file as it is (resumed downloads
// keep working byte for byte).

// gzipTypes are the extensions worth compressing (pictures, sound and
// KTX2 are compressed already).
var gzipTypes = map[string]bool{".glb": true, ".gltf": true, ".vrm": true, ".bin": true, ".json": true}

const (
	gzipMinBytes   = 1024
	gzipMaxBytes   = 64 << 20  // bigger files are sent as they are
	gzipCacheBytes = 256 << 20 // what the shared cache keeps
	gzipMinSaving  = 0.9       // keep the compressed copy only when it is under 90%
	gzipMaxEntries = 4096      // files remembered, compressed or not
)

// AcceptsGzip reports whether an Accept-Encoding header allows gzip.
func AcceptsGzip(ae string) bool { return Accepts(ae, "gzip") }

// Accepts reports whether an Accept-Encoding header names coding and allows it.
func Accepts(ae, coding string) bool {
	for _, part := range strings.Split(ae, ",") {
		f := strings.Fields(strings.ReplaceAll(part, ";", " "))
		if len(f) == 0 || !strings.EqualFold(f[0], coding) {
			continue
		}
		for _, p := range f[1:] {
			if v, ok := strings.CutPrefix(p, "q="); ok {
				q, err := strconv.ParseFloat(v, 64)
				return err == nil && q > 0
			}
		}
		return true
	}
	return false
}

type gzipKey struct {
	handler uint64
	name    string
	size    int64
	mod     int64
}

type gzipEntry struct {
	key  gzipKey
	once sync.Once
	body []byte // nil: not worth compressing (or failed)
	elem *list.Element
}

// gzipCache holds compressed copies, least recently used first out.
type gzipCache struct {
	mu    sync.Mutex
	byKey map[gzipKey]*gzipEntry
	lru   *list.List // front: most recent
	bytes int
	limit int
}

var sharedGzip = &gzipCache{byKey: map[gzipKey]*gzipEntry{}, lru: list.New(), limit: gzipCacheBytes}

var handlerIDs atomic.Uint64

// get returns the compressed bytes for key (reading the file with open on
// the first request), or nil when the file does not gain from gzip.
func (c *gzipCache) get(key gzipKey, open func() (io.ReadCloser, error)) []byte {
	c.mu.Lock()
	e := c.byKey[key]
	if e == nil {
		e = &gzipEntry{key: key}
		c.byKey[key] = e
		e.elem = c.lru.PushFront(e)
	} else {
		c.lru.MoveToFront(e.elem)
	}
	c.mu.Unlock()
	e.once.Do(func() {
		e.body = compress(key.size, open)
		c.mu.Lock()
		defer c.mu.Unlock()
		if c.byKey[key] != e { // evicted while compressing
			return
		}
		c.bytes += len(e.body)
		for (c.bytes > c.limit || c.lru.Len() > gzipMaxEntries) && c.lru.Len() > 1 {
			old := c.lru.Back().Value.(*gzipEntry)
			c.lru.Remove(old.elem)
			delete(c.byKey, old.key)
			c.bytes -= len(old.body)
		}
	})
	return e.body
}

func compress(size int64, open func() (io.ReadCloser, error)) []byte {
	f, err := open()
	if err != nil {
		return nil
	}
	defer f.Close()
	var buf bytes.Buffer
	zw, _ := gzip.NewWriterLevel(&buf, gzip.DefaultCompression)
	zw.ModTime = time.Time{} // the same bytes for the same file
	n, err := io.Copy(zw, f)
	if err != nil || zw.Close() != nil || n != size || float64(buf.Len()) > float64(size)*gzipMinSaving {
		return nil
	}
	return buf.Bytes()
}
