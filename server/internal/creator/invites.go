package creator

import (
	"crypto/sha256"
	"encoding/hex"
	"slices"
	"sort"
	"time"

	"github.com/josephlee222/webspace/server/internal/config"
)

// Invite limits.
const (
	MinInviteDays = 1
	MaxInviteDays = 30
	MaxInviteUses = 1000
	// InvitePath is where an invite link points: webspace://host/_invite/<code>.
	InvitePath = "/_invite/"
)

func hashCode(code string) string {
	sum := sha256.Sum256([]byte(code))
	return hex.EncodeToString(sum[:])
}

// MakeInvite makes an invite that turns its code into the creator role,
// uses times (0: any number) within days. The code is answered once.
func (s *Service) MakeInvite(by string, uses, days int) (Invite, string, error) {
	if days < MinInviteDays || days > MaxInviteDays {
		return Invite{}, "", refuse(ErrForbidden, "an invite lasts %d to %d days", MinInviteDays, MaxInviteDays)
	}
	if uses < 0 || uses > MaxInviteUses {
		return Invite{}, "", refuse(ErrForbidden, "an invite works 1 to %d times, or 0 for any number", MaxInviteUses)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	c, err := s.store.Creators()
	if err != nil {
		return Invite{}, "", err
	}
	now := s.cfg.Now().UTC()
	c.Invites = slices.DeleteFunc(c.Invites, func(i Invite) bool { return !now.Before(i.Expires) })
	if len(c.Invites) >= MaxInvites {
		return Invite{}, "", refuse(ErrLimit, "%d invites are open; delete some first", MaxInvites)
	}
	code := newID(15) // 24 characters, 75 random bits
	inv := Invite{ID: newID(5), Hash: hashCode(code), Uses: uses, Made: now,
		Expires: now.Add(time.Duration(days) * 24 * time.Hour), By: by}
	c.Invites = append(c.Invites, inv)
	if err := s.store.SaveCreators(c); err != nil {
		return Invite{}, "", err
	}
	s.cfg.Log.Info("creator invite made", "id", inv.ID, "uses", uses, "days", days, "by", by)
	return inv, code, nil
}

// Redeem turns an invite code into the creator role for key.
func (s *Service) Redeem(key, code string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	c, err := s.store.Creators()
	if err != nil {
		return err
	}
	now := s.cfg.Now().UTC()
	h := hashCode(code)
	i := slices.IndexFunc(c.Invites, func(inv Invite) bool { return inv.Hash == h })
	if i < 0 || !now.Before(c.Invites[i].Expires) || c.Invites[i].Uses > 0 && c.Invites[i].Used >= c.Invites[i].Uses {
		return refuse(ErrNotFound, "this invite has expired or been used up; ask the host for a new one")
	}
	if s.cfg.Owner(key) || slices.Contains(s.cfg.Creators(), key) ||
		slices.ContainsFunc(c.Grants, func(g Grant) bool { return g.Key == key }) {
		return nil // already a creator: the invite stays for someone else
	}
	if len(c.Grants) >= MaxGrants {
		return refuse(ErrLimit, "this server has as many creators as it takes")
	}
	c.Invites[i].Used++
	c.Grants = append(c.Grants, Grant{Key: key, At: now, Invite: c.Invites[i].ID})
	if err := s.store.SaveCreators(c); err != nil {
		return err
	}
	s.cfg.Log.Info("creator invite used", "id", c.Invites[i].ID, "key", key)
	return nil
}

// DeleteInvite stops an invite working.
func (s *Service) DeleteInvite(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	c, err := s.store.Creators()
	if err != nil {
		return err
	}
	n := len(c.Invites)
	c.Invites = slices.DeleteFunc(c.Invites, func(i Invite) bool { return i.ID == id })
	if len(c.Invites) == n {
		return refuse(ErrNotFound, "no such invite")
	}
	return s.store.SaveCreators(c)
}

// AddCreator gives key the creator role (the `wsd creator add` command).
func (s *Service) AddCreator(key string) error {
	if !config.ValidKey(key) {
		return refuse(ErrForbidden, "%q is not a key", trim(key))
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	c, err := s.store.Creators()
	if err != nil {
		return err
	}
	if slices.ContainsFunc(c.Grants, func(g Grant) bool { return g.Key == key }) {
		return nil
	}
	c.Grants = append(c.Grants, Grant{Key: key, At: s.cfg.Now().UTC()})
	return s.store.SaveCreators(c)
}

// Revoke takes the creator role from key and its spaces offline, in one
// step; they can be restored for DeleteKeep. A wsd.toml creator stays one
// until the file changes.
func (s *Service) Revoke(key string) (spaces int, err error) {
	s.mu.Lock()
	c, err := s.store.Creators()
	if err != nil {
		s.mu.Unlock()
		return 0, err
	}
	n := len(c.Grants)
	c.Grants = slices.DeleteFunc(c.Grants, func(g Grant) bool { return g.Key == key })
	if len(c.Grants) != n {
		err = s.store.SaveCreators(c)
	}
	now := s.cfg.Now().UTC()
	for _, m := range s.store.All() {
		if m.Creator == key && m.Deleted == nil && err == nil {
			m.Deleted = &now
			err = s.store.SaveMeta(m)
			spaces++
		}
	}
	s.mu.Unlock()
	if err != nil {
		return spaces, err
	}
	if len(c.Grants) == n && spaces == 0 && !slices.Contains(s.cfg.Creators(), key) {
		return 0, refuse(ErrNotFound, "that key is not a creator")
	}
	s.cfg.Log.Info("creator revoked", "key", key, "spaces", spaces)
	s.cfg.Changed()
	return spaces, nil
}

// CreatorInfo is one creator for the admin page.
type CreatorInfo struct {
	Key    string    `json:"key"`
	From   string    `json:"from"` // "wsd.toml" or "invite"
	At     time.Time `json:"at,omitzero"`
	Spaces int       `json:"spaces"`
}

// List is the creators and open invites, for the admin page and `wsd
// creator list`.
func (s *Service) List() ([]CreatorInfo, []Invite, error) {
	c, err := s.store.Creators()
	if err != nil {
		return nil, nil, err
	}
	count := map[string]int{}
	for _, m := range s.store.All() {
		if m.Deleted == nil && m.Creator != "" {
			count[m.Creator]++
		}
	}
	out := []CreatorInfo{}
	for _, k := range s.cfg.Creators() {
		out = append(out, CreatorInfo{Key: k, From: "wsd.toml", Spaces: count[k]})
	}
	for _, g := range c.Grants {
		if !slices.Contains(s.cfg.Creators(), g.Key) {
			out = append(out, CreatorInfo{Key: g.Key, From: "invite", At: g.At, Spaces: count[g.Key]})
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Key < out[j].Key })
	now := s.cfg.Now()
	inv := []Invite{}
	for _, i := range c.Invites {
		if now.Before(i.Expires) && (i.Uses == 0 || i.Used < i.Uses) {
			i.Hash = ""
			inv = append(inv, i)
		}
	}
	return out, inv, nil
}

// InviteLink is the link that opens an invite in the app.
func InviteLink(host, code string) string { return "webspace://" + host + InvitePath + code }
