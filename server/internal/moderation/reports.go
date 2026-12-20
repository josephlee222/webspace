package moderation

import (
	"bufio"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"time"

	"github.com/josephlee222/webspace/server/internal/room"
)

// MaxReports is how many reports are kept; the oldest go first.
const MaxReports = 500

// ErrNoReport is returned by Resolve for an unknown id.
var ErrNoReport = errors.New("moderation: no such report")

// Report is one report from the person card.
type Report struct {
	ID         string          `json:"id"`
	At         time.Time       `json:"at"`
	Space      string          `json:"space"`
	Instance   uint16          `json:"instance"`
	Reporter   string          `json:"reporter"`
	Target     string          `json:"target"`
	TargetName string          `json:"target_name"`
	Reason     string          `json:"reason"`
	Note       string          `json:"note,omitempty"`
	Chat       []room.ChatLine `json:"chat"`
	Resolved   bool            `json:"resolved,omitempty"`
}

// Reports keeps reports in memory and, with a file, as JSON lines that
// survive restarts. Safe for concurrent use.
type Reports struct {
	mu   sync.Mutex
	list []Report // oldest first
	file string
	now  func() time.Time
}

// NewReports loads file (when not "") and keeps new reports there.
func NewReports(file string) (*Reports, error) {
	r := &Reports{file: file, now: time.Now}
	if file == "" {
		return r, nil
	}
	f, err := os.Open(file)
	if errors.Is(err, os.ErrNotExist) {
		return r, os.MkdirAll(filepath.Dir(file), 0o755)
	}
	if err != nil {
		return nil, err
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 64<<10), 1<<20)
	for sc.Scan() {
		var rep Report
		if json.Unmarshal(sc.Bytes(), &rep) == nil && rep.ID != "" {
			r.list = append(r.list, rep)
		}
	}
	if len(r.list) > MaxReports {
		r.list = r.list[len(r.list)-MaxReports:]
	}
	return r, sc.Err()
}

// Add stores a report, giving it an id and time.
func (r *Reports) Add(rep Report) Report {
	var id [8]byte
	_, _ = rand.Read(id[:])
	rep.ID = hex.EncodeToString(id[:])
	rep.At = r.now().UTC()
	r.mu.Lock()
	defer r.mu.Unlock()
	r.list = append(r.list, rep)
	if len(r.list) > MaxReports {
		r.list = slices.Delete(r.list, 0, len(r.list)-MaxReports)
		r.rewriteLocked()
	} else {
		r.appendLocked(rep)
	}
	return rep
}

// List returns the reports, newest first.
func (r *Reports) List() []Report {
	r.mu.Lock()
	defer r.mu.Unlock()
	// Never nil: JSON answers list [] rather than null (0.4.0 R1).
	out := make([]Report, len(r.list))
	copy(out, r.list)
	slices.Reverse(out)
	return out
}

// Resolve marks a report done (or open again).
func (r *Reports) Resolve(id string, done bool) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	for i := range r.list {
		if r.list[i].ID == id {
			r.list[i].Resolved = done
			r.rewriteLocked()
			return nil
		}
	}
	return ErrNoReport
}

// Open counts the unresolved reports.
func (r *Reports) Open() int {
	r.mu.Lock()
	defer r.mu.Unlock()
	n := 0
	for _, rep := range r.list {
		if !rep.Resolved {
			n++
		}
	}
	return n
}

func (r *Reports) appendLocked(rep Report) {
	if r.file == "" {
		return
	}
	f, err := os.OpenFile(r.file, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return // memory still has it; the admin page shows it until restart
	}
	defer f.Close()
	b, _ := json.Marshal(rep)
	_, _ = f.Write(append(b, '\n'))
}

func (r *Reports) rewriteLocked() {
	if r.file == "" {
		return
	}
	tmp := r.file + ".tmp"
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return
	}
	w := bufio.NewWriter(f)
	for _, rep := range r.list {
		b, _ := json.Marshal(rep)
		_, _ = w.Write(append(b, '\n'))
	}
	if w.Flush() != nil || f.Close() != nil {
		_ = os.Remove(tmp)
		return
	}
	_ = os.Rename(tmp, r.file)
}
