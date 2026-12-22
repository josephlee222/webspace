package room

import (
	"errors"
	"time"

	"github.com/josephlee222/webspace/server/internal/modstate"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// Role is what wsd.toml [roles] makes a key (v0.3 M15-C).
type Role uint8

const (
	RoleNone Role = iota
	RoleModerator
	RoleOwner
)

// RoleNamed is the role with name ("owner", "moderator"); RoleNone for
// any other name.
func RoleNamed(name string) Role {
	switch name {
	case "owner":
		return RoleOwner
	case "moderator":
		return RoleModerator
	}
	return RoleNone
}

// String is the role's name in the API ("" for none).
func (r Role) String() string {
	switch r {
	case RoleOwner:
		return "owner"
	case RoleModerator:
		return "moderator"
	}
	return ""
}

// Moderation actions a moderator or owner can take on someone in their room.
const (
	ActionKick   = "kick"
	ActionMute   = "mute"
	ActionUnmute = "unmute"
)

// MuteFor is how long a mute from the app lasts (the admin page can lift
// it sooner or set another length).
const MuteFor = 24 * time.Hour

// MutedMessage is the Error text a muted person gets (the app knows it and
// shows its own words).
const MutedMessage = "a moderator muted you in this room"

// ChatMemory is how many recent chat lines a room keeps for reports.
const ChatMemory = 20

// Errors from Moderate and ReportContext.
var (
	ErrNotInRoom   = errors.New("room: you are not in a room of this space")
	ErrNoTarget    = errors.New("room: that person is not in your room")
	ErrNotAllowed  = errors.New("room: your role can't do that to them")
	ErrBadAction   = errors.New("room: unknown action")
	ErrRoomStopped = errors.New("room: the room closed")
)

// ChatLine is one remembered chat line.
type ChatLine struct {
	Key  string    `json:"key"`
	Name string    `json:"name"`
	Text string    `json:"text"`
	At   time.Time `json:"at"`
}

// ReportContext is what a report captures from the room it was made in.
type ReportContext struct {
	Instance   uint16     `json:"instance"`
	TargetName string     `json:"target_name"`
	Chat       []ChatLine `json:"chat"`
}

type modRequest struct {
	actor, target, action string
	reply                 chan error
}

type reportRequest struct {
	reporter, target string
	reply            chan reportReply
}

type reportReply struct {
	ctx ReportContext
	err error
}

// Role is key's role: its wsd.toml role or the one granted on the admin
// page, whichever is higher.
func (m *Manager) Role(key string) Role {
	r := RoleNamed(m.opt.Mod.Role(key))
	if m.opt.Roles != nil {
		r = max(r, m.opt.Roles(key))
	}
	return r
}

func (m *Manager) role(key string) Role { return m.Role(key) }

// roomsOf lists the open rooms of space. Each room goroutine owns its
// client list, so callers ask every room in turn.
func (m *Manager) roomsOf(space string) []*Room {
	m.mu.Lock()
	defer m.mu.Unlock()
	return append([]*Room(nil), m.rooms[space]...)
}

// Moderate applies action (ActionKick, ActionMute, ActionUnmute) from actor
// to target, both public keys, in the room of space where actor is. A key
// may act only on someone of a lower role: owners on moderators and
// everyone else, moderators on people without a role.
func (m *Manager) Moderate(space, actor, target, action string) error {
	switch action {
	case ActionKick, ActionMute, ActionUnmute:
	default:
		return ErrBadAction
	}
	if m.role(actor) <= m.role(target) || actor == target {
		return ErrNotAllowed
	}
	for _, r := range m.roomsOf(space) {
		reply := make(chan error, 1)
		if !r.post(event{kind: evModerate, mod: &modRequest{actor: actor, target: target, action: action, reply: reply}}) {
			continue
		}
		select {
		case err := <-reply:
			if !errors.Is(err, ErrNotInRoom) {
				return err
			}
		case <-r.exited:
		}
	}
	return ErrNotInRoom
}

// ReportContext captures the recent chat of the room of space where
// reporter is, and target's name there.
func (m *Manager) ReportContext(space, reporter, target string) (ReportContext, error) {
	for _, r := range m.roomsOf(space) {
		reply := make(chan reportReply, 1)
		if !r.post(event{kind: evReport, report: &reportRequest{reporter: reporter, target: target, reply: reply}}) {
			continue
		}
		select {
		case got := <-reply:
			if !errors.Is(got.err, ErrNotInRoom) {
				return got.ctx, got.err
			}
		case <-r.exited:
		}
	}
	return ReportContext{}, ErrNotInRoom
}

func (r *Room) byKey(key string) *Client {
	for _, c := range r.clients {
		if c.Key == key {
			return c
		}
	}
	return nil
}

func (r *Room) moderate(q *modRequest) {
	if r.byKey(q.actor) == nil {
		q.reply <- ErrNotInRoom
		return
	}
	t := r.byKey(q.target)
	if t == nil {
		q.reply <- ErrNoTarget
		return
	}
	switch q.action {
	case ActionKick:
		r.drop(t, wsproto.KickReasonKicked, "removed by a moderator")
	case ActionMute:
		// Saved per space, so leaving and coming back keeps it.
		now := r.mgr.now()
		if err := r.mgr.opt.Mod.Mute(modstate.Mute{Space: r.space.Path, Key: t.Key, By: q.actor,
			At: now, Until: now.Add(MuteFor)}); err != nil {
			r.mgr.log.Warn("mute not saved", "space", r.space.Path, "err", err)
		}
		r.reliable(t, protogo.EncodeError(r.b, wsproto.ErrorCodeNotAllowed, MutedMessage))
	case ActionUnmute:
		if _, err := r.mgr.opt.Mod.Unmute(r.space.Path, t.Key); err != nil {
			r.mgr.log.Warn("unmute not saved", "space", r.space.Path, "err", err)
		}
	}
	r.mgr.log.Info("moderation", "space", r.space.Path, "instance", r.instance, "action", q.action,
		"by", q.actor, "target", q.target)
	q.reply <- nil
}

func (r *Room) reportContext(q *reportRequest) {
	if r.byKey(q.reporter) == nil {
		q.reply <- reportReply{err: ErrNotInRoom}
		return
	}
	ctx := ReportContext{Instance: r.instance, Chat: append([]ChatLine(nil), r.chatLog...)}
	if t := r.byKey(q.target); t != nil {
		ctx.TargetName = t.Name
	} else {
		// They may have left: their last chat line still names them.
		for i := len(r.chatLog) - 1; i >= 0; i-- {
			if r.chatLog[i].Key == q.target {
				ctx.TargetName = r.chatLog[i].Name
				break
			}
		}
	}
	q.reply <- reportReply{ctx: ctx}
}

// remember keeps the last ChatMemory lines for reports.
func (r *Room) remember(c *Client, text string, now time.Time) {
	if len(r.chatLog) == ChatMemory {
		copy(r.chatLog, r.chatLog[1:])
		r.chatLog = r.chatLog[:ChatMemory-1]
	}
	r.chatLog = append(r.chatLog, ChatLine{Key: c.Key, Name: c.Name, Text: text, At: now.UTC()})
}
