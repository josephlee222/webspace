package site

import (
	"strconv"
	"time"

	"github.com/josephlee222/webspace/server/internal/gltfstat"
	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/space"
)

// Check is what a space check found.
type Check struct {
	// Problem says why the space cannot serve ("" when it can): its
	// manifest or scene is missing or broken. Such a space stays off the
	// front page and the space lists until it is fixed.
	Problem string
	// Logic says why the space's logic is off ("" when it runs or there is
	// none); the space still serves, without its game.
	Logic string
	// MinApp is the oldest app version the space's logic lets in.
	MinApp string
}

// CheckTTL is how long a space's check is reused: the admin page polls,
// and the front page is public.
const CheckTTL = 10 * time.Second

type checkEntry struct {
	at time.Time
	c  Check
}

// Check checks the space served at path: manifest and scene, logic
// compile, min_app. ok is false when no space is served there.
func (s *Site) Check(path string) (Check, bool) {
	sp, ok := s.reg.Load().byPath[path]
	if !ok {
		return Check{}, false
	}
	return s.check(sp), true
}

func (s *Site) check(sp *Space) Check {
	now := time.Now()
	if e, ok := s.checks.Load(sp.key); ok && now.Sub(e.(checkEntry).at) < CheckTTL {
		return e.(checkEntry).c
	}
	c := checkSpace(sp)
	if old, ok := s.checks.Swap(sp.key, checkEntry{at: now, c: c}); !ok || old.(checkEntry).c != c {
		if c.Problem != "" {
			s.log.Warn("space broken", "path", sp.Path, "problem", c.Problem)
		} else if c.Logic != "" {
			s.log.Warn("space logic off", "path", sp.Path, "problem", c.Logic)
		} else if ok {
			s.log.Info("space ok", "path", sp.Path)
		}
	}
	return c
}

func checkSpace(sp *Space) Check {
	var c Check
	if _, err := sp.manifest.Get(); err != nil {
		c.Problem = "manifest: " + err.Error()
		return c
	}
	p, problems := loadLogicOf(sp)
	if p == nil && len(problems) > 0 {
		c.Logic = problems[0]
		if len(problems) > 1 {
			c.Logic += " (and " + plural(len(problems)-1, "more problem") + ")"
		}
	}
	if p != nil && p.Public != nil {
		c.MinApp = p.Public.MinApp
	}
	return c
}

func plural(n int, word string) string {
	if n != 1 {
		word += "s"
	}
	return strconv.Itoa(n) + " " + word
}

func loadLogicOf(sp *Space) (*logic.Program, []string) {
	p, problems, err := space.LoadLogic(sp.dir)
	if err != nil {
		return nil, []string{err.Error()}
	}
	return p, problems
}

// Spawns is where the spawn points of the space served at path stand, by name,
// and which one people arrive at. Rooms ask when they put stand-in players in
// a draft.
func (s *Site) Spawns(path string) (map[string]gltfstat.Spawn, string) {
	sp, ok := s.reg.Load().byPath[path]
	if !ok {
		return nil, ""
	}
	points, first, err := space.Spawns(sp.dir)
	if err != nil {
		s.log.Warn("spawn points", "space", path, "err", err)
	}
	return points, first
}

// listed reports whether a space goes on the front page and the space
// lists: not hidden, and its check found no problem.
func (s *Site) listed(sp *Space) bool { return !sp.Hidden && s.check(sp).Problem == "" }
