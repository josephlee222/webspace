package saved

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// Backups: with Config.BackupDir set, the writer copies the store there
// every BackupEvery (a hot copy: rooms keep running) and keeps the newest
// BackupKeep files, named logic-YYYYMMDD-HHMMSS.db (UTC).
const (
	DefaultBackupEvery = 24 * time.Hour
	DefaultBackupKeep  = 14
	backupLayout       = "20060102-150405"
)

// BackupName is the file name of a backup taken at t.
func BackupName(t time.Time) string { return "logic-" + t.UTC().Format(backupLayout) + ".db" }

func backupTime(name string) (time.Time, bool) {
	s, ok := strings.CutPrefix(name, "logic-")
	if !ok {
		return time.Time{}, false
	}
	s, ok = strings.CutSuffix(s, ".db")
	if !ok {
		return time.Time{}, false
	}
	t, err := time.Parse(backupLayout, s)
	return t, err == nil
}

// backups lists the backup files in dir, oldest first.
func backups(dir string) []string {
	ents, _ := os.ReadDir(dir)
	var out []string
	for _, e := range ents {
		if _, ok := backupTime(e.Name()); ok && !e.IsDir() {
			out = append(out, e.Name())
		}
	}
	sort.Strings(out) // the layout sorts by time
	return out
}

// BackupNow writes a backup to Config.BackupDir and deletes the oldest past
// BackupKeep. It returns the new file's path.
func (r *Registry) BackupNow() (string, error) {
	dir := r.cfg.BackupDir
	if dir == "" {
		return "", fmt.Errorf("no backup folder ([store] backup_dir)")
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	now := r.cfg.Now()
	path := filepath.Join(dir, BackupName(now))
	tmp, err := os.CreateTemp(dir, ".logic-*.tmp")
	if err != nil {
		return "", err
	}
	err = r.Data().Backup(tmp)
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = os.Rename(tmp.Name(), path)
	}
	if err != nil {
		os.Remove(tmp.Name())
		return "", err
	}
	list := backups(dir)
	for len(list) > r.cfg.BackupKeep {
		os.Remove(filepath.Join(dir, list[0]))
		list = list[1:]
	}
	r.mu.Lock()
	r.lastBackup = now
	r.mu.Unlock()
	r.log.Info("saved data backed up", "file", path, "kept", len(list))
	return path, nil
}

// backupIfDue backs up when the store is open and the newest backup is
// BackupEvery old.
func (r *Registry) backupIfDue() {
	if r.cfg.BackupDir == "" {
		return
	}
	r.mu.Lock()
	open, last := r.st != nil, r.lastBackup
	r.mu.Unlock()
	if !open {
		return // nothing saved yet
	}
	if last.IsZero() {
		if list := backups(r.cfg.BackupDir); len(list) > 0 {
			last, _ = backupTime(list[len(list)-1])
		}
	}
	if r.cfg.Now().Sub(last) < r.cfg.BackupEvery {
		r.mu.Lock()
		r.lastBackup = last
		r.mu.Unlock()
		return
	}
	if _, err := r.BackupNow(); err != nil {
		r.log.Error("saved data backup failed", "dir", r.cfg.BackupDir, "err", err)
		r.mu.Lock()
		r.lastBackup = r.cfg.Now() // try again after BackupEvery, not every 2 s
		r.mu.Unlock()
	}
}
