package creator

import (
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/httpjson"
	"github.com/josephlee222/webspace/server/internal/space"
	"github.com/josephlee222/webspace/server/internal/textclean"
	"github.com/josephlee222/webspace/server/internal/voxbuild"
)

// Remixing: a copy of a published space's source that someone else goes on
// with. Nobody may until the space's creator (or an owner) says who: people
// they allow, who ask first, or anyone. A copy is always the live revision,
// never the draft, and nothing else of the space: saved data and players
// never leave the server. It names the space it came from (credits[]).

// Who may remix a space (contract.RemixWho).
const (
	RemixNobody  = "nobody"
	RemixAllowed = "allowed"
	RemixAnyone  = "anyone"
)

// Limits on requests and copies.
const (
	MaxAsks       = 100 // open requests of one space
	MaxAllowed    = 500 // people one space allows
	maxDeclined   = 500
	asksPerHour   = 20
	copiesPerHour = 30
	askAgain      = contract.RemixAskAgainDays * 24 * time.Hour
)

// Remix is who may remix a space, who asks to and who was allowed.
type Remix struct {
	Who string `json:"who"`
	// Name is the maker's, shown with the space and in the credits of its
	// remixes; "" when they don't want it shown.
	Name    string    `json:"name,omitempty"`
	Asks    []Ask     `json:"asks"`
	Allowed []Allowed `json:"allowed"`
	// Declined keeps someone told "Not now" from asking again at once.
	Declined []Allowed `json:"declined,omitempty"`
}

// Ask is one open request.
type Ask struct {
	Key     string    `json:"key"`
	Name    string    `json:"name"`
	Message string    `json:"message"`
	At      time.Time `json:"at"`
}

// Allowed is someone who may remix the space, since At.
type Allowed struct {
	Key  string    `json:"key"`
	Name string    `json:"name"`
	At   time.Time `json:"at"`
}

// Remix reads who may remix a space: nobody when nothing was chosen, or when
// the file can't be read.
func (s Store) Remix(id string) Remix {
	var r Remix
	if err := readJSONFile(filepath.Join(s.spaceDir(id), remixFile), &r); err != nil || !slices.Contains(contract.RemixWho, r.Who) {
		r = Remix{Who: RemixNobody}
	}
	if r.Asks == nil {
		r.Asks = []Ask{}
	}
	if r.Allowed == nil {
		r.Allowed = []Allowed{}
	}
	return r
}

func (s Store) saveRemix(id string, r Remix) error {
	return writeJSONFile(filepath.Join(s.spaceDir(id), remixFile), r)
}

func byKey(key string) func(Allowed) bool { return func(a Allowed) bool { return a.Key == key } }

// SetRemix chooses who may remix a space and the name its credits show ("":
// none). Closing it answers the open requests by dropping them; people
// allowed before stay on the list, for when it opens again.
func (s *Service) SetRemix(a Actor, id, who, name string) error {
	if !slices.Contains(contract.RemixWho, who) {
		return refuse(ErrForbidden, "who may remix is %s", strings.Join(contract.RemixWho, ", "))
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	m, err := s.manage(a, id, "only the space's creator or an owner can choose who may remix it")
	if err != nil {
		return err
	}
	r := s.store.Remix(m.ID)
	r.Who, r.Name = who, textclean.Line(name, contract.MaxNameLen)
	if who != RemixAllowed {
		r.Asks = []Ask{}
	}
	if err := s.store.saveRemix(m.ID, r); err != nil {
		return err
	}
	s.cfg.Log.Info("creator space remixing", "path", m.Path, "who", who, "by", a.Name())
	return nil
}

// manage reads a live space the actor may manage; the caller holds mu.
func (s *Service) manage(a Actor, id, otherwise string) (*Meta, error) {
	m, err := s.get(a, id)
	if err != nil {
		return nil, err
	}
	if m.Deleted != nil {
		return nil, refuse(ErrNotFound, "no such space")
	}
	if !s.mayManage(a, m) {
		return nil, refuse(ErrForbidden, "%s", otherwise)
	}
	return m, nil
}

// AnswerRemix lets key remix the space, or not: Not now for someone who
// asked, and for someone allowed before it takes that back.
func (s *Service) AnswerRemix(a Actor, id, key string, allow bool) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	m, err := s.manage(a, id, "only the space's creator or an owner can answer")
	if err != nil {
		return err
	}
	r := s.store.Remix(m.ID)
	i := slices.IndexFunc(r.Asks, func(x Ask) bool { return x.Key == key })
	had := slices.ContainsFunc(r.Allowed, byKey(key))
	if i < 0 && !had {
		return refuse(ErrNotFound, "they have not asked, or took it back")
	}
	now := s.cfg.Now().UTC()
	name := ""
	if i >= 0 {
		name = r.Asks[i].Name
		r.Asks = slices.Delete(r.Asks, i, i+1)
	}
	switch {
	case allow && !had:
		if len(r.Allowed) >= MaxAllowed {
			return refuse(ErrLimit, "a space allows at most %d people; take someone off, or let anyone remix it", MaxAllowed)
		}
		r.Allowed = append(r.Allowed, Allowed{Key: key, Name: name, At: now})
	case !allow:
		r.Allowed = slices.DeleteFunc(r.Allowed, byKey(key))
		r.Declined = slices.DeleteFunc(r.Declined, func(d Allowed) bool { return d.Key == key || now.Sub(d.At) > askAgain })
		if len(r.Declined) >= maxDeclined {
			r.Declined = slices.Delete(r.Declined, 0, 1)
		}
		r.Declined = append(r.Declined, Allowed{Key: key, Name: name, At: now})
	}
	return s.store.saveRemix(m.ID, r)
}

// published finds the live space at an address (nil: none, or not a creator
// space). Drafts have no address here.
func (s *Service) published(p string) *Meta {
	p, err := config.CleanPath(p)
	if err != nil {
		return nil
	}
	for _, m := range s.store.All() {
		if m.Path == p && m.Deleted == nil && m.Live > 0 {
			return m
		}
	}
	return nil
}

// mayRemix reports whether key may copy the published source now.
func (s *Service) mayRemix(key string, m *Meta, r Remix) bool {
	return r.Who == RemixAnyone || s.mayEdit(Actor{Key: key}, m) ||
		r.Who == RemixAllowed && slices.ContainsFunc(r.Allowed, byKey(key))
}

// RemixView is what a visitor sees of a published creator space.
type RemixView struct {
	Path     string    `json:"path"`
	Title    string    `json:"title"`
	By       string    `json:"by,omitempty"`
	Revision int       `json:"revision"`
	At       time.Time `json:"at"`
	Who      string    `json:"who"`
	// State is where this visitor stands, once signed in: "may" (copy it),
	// "asked", "later" (told Not now, until Again) or "" (may ask, when Who
	// is "allowed").
	State string     `json:"state"`
	Again *time.Time `json:"again,omitempty"`
}

// RemixInfo is the view of the space at p for key ("": signed in as nobody).
func (s *Service) RemixInfo(key, p string) (*RemixView, error) {
	m := s.published(p)
	if m == nil {
		return nil, refuse(ErrNotFound, "no space made in the app is there")
	}
	r := s.store.Remix(m.ID)
	v := &RemixView{Path: m.Path, Title: m.Title, By: r.Name, Revision: m.Live, Who: r.Who}
	for _, rev := range m.Revisions {
		if rev.N == m.Live {
			v.At = rev.At
		}
	}
	if key == "" {
		return v, nil
	}
	switch {
	case s.mayRemix(key, m, r):
		v.State = "may"
	case slices.ContainsFunc(r.Asks, func(x Ask) bool { return x.Key == key }):
		v.State = "asked"
	case r.Who == RemixAllowed:
		if again := s.declinedUntil(r, key); !again.IsZero() {
			v.State, v.Again = "later", &again
		}
	}
	return v, nil
}

// declinedUntil is when key may ask again (zero: now).
func (s *Service) declinedUntil(r Remix, key string) time.Time {
	for _, d := range r.Declined {
		if d.Key == key && s.cfg.Now().Sub(d.At) < askAgain {
			return d.At.Add(askAgain)
		}
	}
	return time.Time{}
}

// AskRemix asks the maker of the space at p. One open request per person: a
// second one takes its place.
func (s *Service) AskRemix(key, p, name, message string) error {
	if ok, wait := s.asks.Allow(key); !ok {
		return refuse(ErrLimit, "too many requests; try again in %s", wait.Round(time.Minute))
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	m := s.published(p)
	if m == nil {
		return refuse(ErrNotFound, "no space made in the app is there")
	}
	r := s.store.Remix(m.ID)
	if s.mayRemix(key, m, r) {
		return refuse(ErrConflict, "you may remix this space already")
	}
	if r.Who != RemixAllowed {
		return refuse(ErrForbidden, "this space can't be remixed")
	}
	if s.cfg.Muted(m.Path, key) {
		return refuse(ErrForbidden, "a moderator has muted you in this space")
	}
	if again := s.declinedUntil(r, key); !again.IsZero() {
		return refuse(ErrForbidden, "not now; you can ask again on %s", again.Format("2 January"))
	}
	ask := Ask{Key: key, Name: textclean.Line(name, contract.MaxNameLen),
		Message: textclean.Line(message, contract.MaxRemixMessage), At: s.cfg.Now().UTC()}
	r.Asks = slices.DeleteFunc(r.Asks, func(x Ask) bool { return x.Key == key })
	if len(r.Asks) >= MaxAsks {
		return refuse(ErrLimit, "too many people are asking at the moment; try again another day")
	}
	r.Asks = append(r.Asks, ask)
	return s.store.saveRemix(m.ID, r)
}

// UnaskRemix takes key's request for the space at p back.
func (s *Service) UnaskRemix(key, p string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	m := s.published(p)
	if m == nil {
		return refuse(ErrNotFound, "no space made in the app is there")
	}
	r := s.store.Remix(m.ID)
	n := len(r.Asks)
	if r.Asks = slices.DeleteFunc(r.Asks, func(x Ask) bool { return x.Key == key }); len(r.Asks) == n {
		return nil
	}
	return s.store.saveRemix(m.ID, r)
}

// RemixSource is the live revision's source for someone who may remix it,
// with the space first in its credits. host is the server's name in the
// credit's address. get reads a file of it.
func (s *Service) RemixSource(key, p, host string) (m *Meta, src Manifest, get func(sha string) ([]byte, error), err error) {
	m = s.published(p)
	if m == nil {
		return nil, nil, nil, refuse(ErrNotFound, "no space made in the app is there")
	}
	r := s.store.Remix(m.ID)
	if !s.mayRemix(key, m, r) {
		return nil, nil, nil, refuse(ErrForbidden, "ask to remix this space first")
	}
	if ok, wait := s.copies.Allow(key); !ok {
		return nil, nil, nil, refuse(ErrLimit, "too many copies; try again in %s", wait.Round(time.Minute))
	}
	live, err := s.store.RevSource(m.ID, m.Live)
	if err != nil {
		return nil, nil, nil, err
	}
	credit := space.Credit{Title: textclean.Line(m.Title, contract.MaxCreditTitle), By: r.Name, Address: host + m.Path}
	if credit.Title == "" {
		credit.Title = m.Path
	}
	if credit.Check() != "" {
		credit.Address = ""
	}
	src = slices.Clone(live)
	i := slices.IndexFunc(src, func(f File) bool { return f.Path == voxbuild.Source })
	if i < 0 {
		return nil, nil, nil, refuse(ErrConflict, "this space has no source to copy")
	}
	doc, err := s.store.Blob(m.ID, src[i].SHA)
	if err == nil {
		doc, err = voxbuild.AddCredit(doc, credit)
	}
	if err != nil {
		return nil, nil, nil, err
	}
	sum := sha256.Sum256(doc)
	mine := hex.EncodeToString(sum[:])
	src[i].SHA, src[i].Size = mine, int64(len(doc))
	s.cfg.Log.Info("creator space remixed", "path", m.Path, "revision", m.Live, "by", key)
	return m, src, func(sha string) ([]byte, error) {
		if sha == mine {
			return doc, nil
		}
		return s.store.Blob(m.ID, sha)
	}, nil
}

// --- the API ----------------------------------------------------------------

func (s *Service) handleSetRemix(w http.ResponseWriter, r *http.Request, a Actor) {
	var req struct {
		Who  string `json:"who"`
		Name string `json:"name"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	s.done(w, s.SetRemix(a, r.PathValue("id"), req.Who, req.Name))
}

func (s *Service) handleAnswer(w http.ResponseWriter, r *http.Request, a Actor) {
	var req struct {
		Key   string `json:"key"`
		Allow bool   `json:"allow"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	s.done(w, s.AnswerRemix(a, r.PathValue("id"), req.Key, req.Allow))
}

func (s *Service) handleRemix(w http.ResponseWriter, r *http.Request) {
	key, _ := s.keyOf(r, false)
	v, err := s.RemixInfo(key, r.URL.Query().Get("path"))
	if err != nil {
		s.fail(w, err)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	httpjson.Write(w, http.StatusOK, v)
}

func (s *Service) handleAsk(w http.ResponseWriter, r *http.Request, a Actor) {
	var req struct {
		Path    string `json:"path"`
		Name    string `json:"name"`
		Message string `json:"message"`
	}
	if !readJSON(w, r, &req, maxJSON) {
		return
	}
	s.done(w, s.AskRemix(a.Key, req.Path, req.Name, req.Message))
}

func (s *Service) handleUnask(w http.ResponseWriter, r *http.Request, a Actor) {
	s.done(w, s.UnaskRemix(a.Key, r.URL.Query().Get("path")))
}

func (s *Service) handleRemixSource(w http.ResponseWriter, r *http.Request, a Actor) {
	m, src, get, err := s.RemixSource(a.Key, r.URL.Query().Get("path"), r.Host)
	if err != nil {
		s.fail(w, err)
		return
	}
	s.sendZip(w, zipName(m), src, get)
}

// done answers a write with nothing to say.
func (s *Service) done(w http.ResponseWriter, err error) {
	if err != nil {
		s.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
