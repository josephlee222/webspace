package site

import (
	"io/fs"
	"path/filepath"
	"strings"
	"time"
)

// Summary is a served space as the admin page's Spaces tab shows it.
type Summary struct {
	Title       string
	Description string
	// Thumbnail is the picture's path on this server ("/plaza/thumb.jpg"),
	// "" without one.
	Thumbnail string
	Hidden    bool
	// Bytes is the size of the space's folder on disk.
	Bytes int64
}

// SizeTTL is how long a folder's measured size is reused.
const SizeTTL = time.Minute

type sizeEntry struct {
	at    time.Time
	bytes int64
}

// Summary describes the space served at path; ok is false when none is.
func (s *Site) Summary(path string) (Summary, bool) {
	sp, ok := s.reg.Load().byPath[path]
	if !ok {
		return Summary{}, false
	}
	out := describe(sp)
	now := time.Now()
	if e, ok := s.sizes.Load(sp.key); ok && now.Sub(e.(sizeEntry).at) < SizeTTL {
		out.Bytes = e.(sizeEntry).bytes
	} else {
		out.Bytes = folderBytes(sp.dir)
		s.sizes.Store(sp.key, sizeEntry{at: now, bytes: out.Bytes})
	}
	return out, true
}

// describe is a space's title, description, thumbnail and hidden flag,
// without measuring its folder.
func describe(sp *Space) Summary {
	out := Summary{Title: strings.TrimPrefix(sp.Path, "/"), Hidden: sp.Hidden}
	if m, err := sp.manifest.Get(); err == nil {
		if m.Title != "" {
			out.Title = m.Title
		}
		out.Description = m.Description
		if m.Thumbnail != "" {
			out.Thumbnail = strings.TrimSuffix(sp.Path, "/") + "/" + strings.TrimPrefix(m.Thumbnail, "./")
		}
	}
	return out
}

func folderBytes(dir string) int64 {
	var n int64
	_ = filepath.WalkDir(dir, func(_ string, d fs.DirEntry, err error) error {
		if err == nil && d.Type().IsRegular() {
			if fi, err := d.Info(); err == nil {
				n += fi.Size()
			}
		}
		return nil
	})
	return n
}
