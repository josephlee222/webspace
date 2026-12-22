package protogo

import (
	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// Plain Go values for the v1 messages, with Encode* builders and Read*
// views. wsd and the load bot use these; nothing here allocates per avatar
// on the encode path beyond the builder's own buffer.

// Avatar is one AvatarState: a quantised pose.
type Avatar struct {
	ID    uint32
	Pos   [3]uint16
	Vel   [3]int16
	Rot   uint32
	Anim  uint8
	Flags uint8
}

// User is a UserInfo.
type User struct {
	ID        uint32
	Name      string
	AvatarURL string
	Key       string
}

// Snapshot is a Snapshot table.
type Snapshot struct {
	Tick         uint32
	Baseline     uint32
	LastInputSeq uint32
	Avatars      []Avatar
	Removed      []uint32
}

// Welcome is a Welcome table.
type Welcome struct {
	YourID       uint32
	TickRate     uint8
	Bounds       Bounds
	ServerTimeUS uint64
	Instance     uint16
	MaxSpeed     float32
	Users        []User
	Snapshot     Snapshot
	// Protocol is the version the server uses with this client (0 from a
	// version 2 server, which means 2).
	Protocol uint16
}

// Hello is a Hello table.
type Hello struct {
	Name, AvatarURL, ClientVersion string
	// Protocol is the newest version the client understands (0: the
	// envelope's version, as from a version 2 client).
	Protocol uint16
	// Version is the envelope's version (read only).
	Version wsproto.ProtocolVersion
}

// Input is an Input table.
type Input struct {
	Seq, AckTick uint32
	State        Avatar
}

func avatar(b *flatbuffers.Builder, a Avatar) flatbuffers.UOffsetT {
	return wsproto.CreateAvatarState(b, a.ID, a.Pos[0], a.Pos[1], a.Pos[2], a.Vel[0], a.Vel[1], a.Vel[2], a.Rot, a.Anim, a.Flags)
}

func user(b *flatbuffers.Builder, u User) flatbuffers.UOffsetT {
	name := b.CreateString(u.Name)
	url := b.CreateString(u.AvatarURL)
	key := b.CreateString(u.Key)
	wsproto.UserInfoStart(b)
	wsproto.UserInfoAddId(b, u.ID)
	wsproto.UserInfoAddName(b, name)
	wsproto.UserInfoAddAvatarUrl(b, url)
	wsproto.UserInfoAddKey(b, key)
	return wsproto.UserInfoEnd(b)
}

func snapshot(b *flatbuffers.Builder, s Snapshot) flatbuffers.UOffsetT {
	var removed flatbuffers.UOffsetT
	if len(s.Removed) > 0 {
		wsproto.SnapshotStartRemovedVector(b, len(s.Removed))
		for i := len(s.Removed) - 1; i >= 0; i-- {
			b.PrependUint32(s.Removed[i])
		}
		removed = b.EndVector(len(s.Removed))
	}
	wsproto.SnapshotStartAvatarsVector(b, len(s.Avatars))
	for i := len(s.Avatars) - 1; i >= 0; i-- {
		avatar(b, s.Avatars[i])
	}
	avatars := b.EndVector(len(s.Avatars))
	wsproto.SnapshotStart(b)
	wsproto.SnapshotAddTick(b, s.Tick)
	wsproto.SnapshotAddBaseline(b, s.Baseline)
	wsproto.SnapshotAddLastInputSeq(b, s.LastInputSeq)
	wsproto.SnapshotAddAvatars(b, avatars)
	if removed != 0 {
		wsproto.SnapshotAddRemoved(b, removed)
	}
	return wsproto.SnapshotEnd(b)
}

// EncodeHello builds an Envelope holding a Hello.
func EncodeHello(b *flatbuffers.Builder, h Hello) []byte {
	b.Reset()
	name := b.CreateString(h.Name)
	url := b.CreateString(h.AvatarURL)
	ver := b.CreateString(h.ClientVersion)
	wsproto.HelloStart(b)
	wsproto.HelloAddName(b, name)
	wsproto.HelloAddAvatarUrl(b, url)
	wsproto.HelloAddClientVersion(b, ver)
	wsproto.HelloAddProtocol(b, h.Protocol)
	// V2 on the envelope: every version 2 server reads a Hello, and
	// Hello.protocol tells newer servers what the client can do.
	return finishVersion(b, wsproto.ProtocolVersionV2, wsproto.MessageHello, wsproto.HelloEnd(b))
}

// EncodeWelcome builds an Envelope holding a Welcome.
func EncodeWelcome(b *flatbuffers.Builder, w Welcome) []byte {
	b.Reset()
	snap := snapshot(b, w.Snapshot)
	offs := make([]flatbuffers.UOffsetT, len(w.Users))
	for i, u := range w.Users {
		offs[i] = user(b, u)
	}
	b.StartVector(4, len(offs), 4)
	for i := len(offs) - 1; i >= 0; i-- {
		b.PrependUOffsetT(offs[i])
	}
	users := b.EndVector(len(offs))
	wsproto.WelcomeStart(b)
	wsproto.WelcomeAddYourId(b, w.YourID)
	wsproto.WelcomeAddTickRate(b, w.TickRate)
	wsproto.WelcomeAddBounds(b, wsproto.CreateAabb(b,
		float32(w.Bounds.Min[0]), float32(w.Bounds.Min[1]), float32(w.Bounds.Min[2]),
		float32(w.Bounds.Max[0]), float32(w.Bounds.Max[1]), float32(w.Bounds.Max[2])))
	wsproto.WelcomeAddServerTimeUs(b, w.ServerTimeUS)
	wsproto.WelcomeAddInstance(b, w.Instance)
	wsproto.WelcomeAddMaxSpeed(b, w.MaxSpeed)
	wsproto.WelcomeAddUsers(b, users)
	wsproto.WelcomeAddSnapshot(b, snap)
	wsproto.WelcomeAddProtocol(b, w.Protocol)
	return finish(b, wsproto.MessageWelcome, wsproto.WelcomeEnd(b))
}

// EncodeInput builds an Envelope holding an Input.
func EncodeInput(b *flatbuffers.Builder, in Input) []byte {
	b.Reset()
	wsproto.InputStart(b)
	wsproto.InputAddSeq(b, in.Seq)
	wsproto.InputAddAckTick(b, in.AckTick)
	wsproto.InputAddState(b, avatar(b, in.State))
	return finish(b, wsproto.MessageInput, wsproto.InputEnd(b))
}

// EncodeSnapshot builds an Envelope holding a Snapshot.
func EncodeSnapshot(b *flatbuffers.Builder, s Snapshot) []byte {
	b.Reset()
	return finish(b, wsproto.MessageSnapshot, snapshot(b, s))
}

// EncodeJoin builds an Envelope holding a Join.
func EncodeJoin(b *flatbuffers.Builder, u User) []byte {
	b.Reset()
	uo := user(b, u)
	wsproto.JoinStart(b)
	wsproto.JoinAddUser(b, uo)
	return finish(b, wsproto.MessageJoin, wsproto.JoinEnd(b))
}

// EncodeLeave builds an Envelope holding a Leave.
func EncodeLeave(b *flatbuffers.Builder, id uint32) []byte {
	b.Reset()
	wsproto.LeaveStart(b)
	wsproto.LeaveAddId(b, id)
	return finish(b, wsproto.MessageLeave, wsproto.LeaveEnd(b))
}

// EncodeChat builds an Envelope holding a Chat.
func EncodeChat(b *flatbuffers.Builder, from uint32, text string) []byte {
	b.Reset()
	t := b.CreateString(text)
	wsproto.ChatStart(b)
	wsproto.ChatAddFrom(b, from)
	wsproto.ChatAddText(b, t)
	return finish(b, wsproto.MessageChat, wsproto.ChatEnd(b))
}

// EncodeEmote builds an Envelope holding an Emote.
func EncodeEmote(b *flatbuffers.Builder, from uint32, emote uint16) []byte {
	b.Reset()
	wsproto.EmoteStart(b)
	wsproto.EmoteAddFrom(b, from)
	wsproto.EmoteAddEmote(b, emote)
	return finish(b, wsproto.MessageEmote, wsproto.EmoteEnd(b))
}

// EncodeKick builds an Envelope holding a Kick.
func EncodeKick(b *flatbuffers.Builder, reason wsproto.KickReason, message string) []byte {
	b.Reset()
	m := b.CreateString(message)
	wsproto.KickStart(b)
	wsproto.KickAddReason(b, reason)
	wsproto.KickAddMessage(b, m)
	return finish(b, wsproto.MessageKick, wsproto.KickEnd(b))
}

// EncodeError builds an Envelope holding an Error.
func EncodeError(b *flatbuffers.Builder, code wsproto.ErrorCode, message string) []byte {
	b.Reset()
	m := b.CreateString(message)
	wsproto.ErrorStart(b)
	wsproto.ErrorAddCode(b, code)
	wsproto.ErrorAddMessage(b, m)
	return finish(b, wsproto.MessageError, wsproto.ErrorEnd(b))
}

// table returns the union payload of env, or false.
func table(env *wsproto.Envelope) (flatbuffers.Table, bool) {
	var t flatbuffers.Table
	ok := env.Message(&t)
	return t, ok
}

func readAvatar(s *wsproto.AvatarState) Avatar {
	var p wsproto.QPos
	var v wsproto.QVel
	s.Pos(&p)
	s.Vel(&v)
	return Avatar{
		ID: s.Id(), Pos: [3]uint16{p.X(), p.Y(), p.Z()}, Vel: [3]int16{v.X(), v.Y(), v.Z()},
		Rot: s.Rot(), Anim: s.Anim(), Flags: s.Flags(),
	}
}

func readUser(u *wsproto.UserInfo) User {
	return User{ID: u.Id(), Name: string(u.Name()), AvatarURL: string(u.AvatarUrl()), Key: string(u.Key())}
}

func readSnapshot(s *wsproto.Snapshot) Snapshot {
	out := Snapshot{Tick: s.Tick(), Baseline: s.Baseline(), LastInputSeq: s.LastInputSeq()}
	var a wsproto.AvatarState
	for i := range s.AvatarsLength() {
		if s.Avatars(&a, i) {
			out.Avatars = append(out.Avatars, readAvatar(&a))
		}
	}
	for i := range s.RemovedLength() {
		out.Removed = append(out.Removed, s.Removed(i))
	}
	return out
}

// ReadHello returns the Hello in env.
func ReadHello(env *wsproto.Envelope) (Hello, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageHello {
		return Hello{}, false
	}
	var h wsproto.Hello
	h.Init(t.Bytes, t.Pos)
	return Hello{Name: string(h.Name()), AvatarURL: string(h.AvatarUrl()), ClientVersion: string(h.ClientVersion()),
		Protocol: h.Protocol(), Version: env.Version()}, true
}

// ReadInput returns the Input in env. An Input without a state is rejected.
func ReadInput(env *wsproto.Envelope) (Input, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageInput {
		return Input{}, false
	}
	var in wsproto.Input
	in.Init(t.Bytes, t.Pos)
	var s wsproto.AvatarState
	if in.State(&s) == nil {
		return Input{}, false
	}
	return Input{Seq: in.Seq(), AckTick: in.AckTick(), State: readAvatar(&s)}, true
}

// ReadSnapshot returns the Snapshot in env.
func ReadSnapshot(env *wsproto.Envelope) (Snapshot, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageSnapshot {
		return Snapshot{}, false
	}
	var s wsproto.Snapshot
	s.Init(t.Bytes, t.Pos)
	return readSnapshot(&s), true
}

// ReadWelcome returns the Welcome in env.
func ReadWelcome(env *wsproto.Envelope) (Welcome, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageWelcome {
		return Welcome{}, false
	}
	var w wsproto.Welcome
	w.Init(t.Bytes, t.Pos)
	out := Welcome{
		YourID: w.YourId(), TickRate: w.TickRate(), ServerTimeUS: w.ServerTimeUs(),
		Instance: w.Instance(), MaxSpeed: w.MaxSpeed(), Protocol: w.Protocol(),
	}
	var box wsproto.Aabb
	if w.Bounds(&box) != nil {
		out.Bounds = BoundsOf(&box)
	}
	var u wsproto.UserInfo
	for i := range w.UsersLength() {
		if w.Users(&u, i) {
			out.Users = append(out.Users, readUser(&u))
		}
	}
	var s wsproto.Snapshot
	if w.Snapshot(&s) != nil {
		out.Snapshot = readSnapshot(&s)
	}
	return out, true
}

// ReadJoin returns the user in a Join.
func ReadJoin(env *wsproto.Envelope) (User, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageJoin {
		return User{}, false
	}
	var j wsproto.Join
	j.Init(t.Bytes, t.Pos)
	var u wsproto.UserInfo
	if j.User(&u) == nil {
		return User{}, false
	}
	return readUser(&u), true
}

// ReadLeave returns the id in a Leave.
func ReadLeave(env *wsproto.Envelope) (uint32, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageLeave {
		return 0, false
	}
	var l wsproto.Leave
	l.Init(t.Bytes, t.Pos)
	return l.Id(), true
}

// ReadChat returns a Chat's sender and text.
func ReadChat(env *wsproto.Envelope) (from uint32, text string, ok bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageChat {
		return 0, "", false
	}
	var c wsproto.Chat
	c.Init(t.Bytes, t.Pos)
	return c.From(), string(c.Text()), true
}

// ReadEmote returns an Emote's sender and emote id.
func ReadEmote(env *wsproto.Envelope) (from uint32, emote uint16, ok bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageEmote {
		return 0, 0, false
	}
	var e wsproto.Emote
	e.Init(t.Bytes, t.Pos)
	return e.From(), e.Emote(), true
}

// ReadKick returns a Kick's reason and message.
func ReadKick(env *wsproto.Envelope) (wsproto.KickReason, string, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageKick {
		return 0, "", false
	}
	var k wsproto.Kick
	k.Init(t.Bytes, t.Pos)
	return k.Reason(), string(k.Message()), true
}

// ReadError returns an Error's code and message.
func ReadError(env *wsproto.Envelope) (wsproto.ErrorCode, string, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageError {
		return 0, "", false
	}
	var e wsproto.Error
	e.Init(t.Bytes, t.Pos)
	return e.Code(), string(e.Message()), true
}

// ReadPing returns the client time in a Ping.
func ReadPing(env *wsproto.Envelope) (uint64, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessagePing {
		return 0, false
	}
	var p wsproto.Ping
	p.Init(t.Bytes, t.Pos)
	return p.ClientTimeUs(), true
}

// ReadPong returns the times in a Pong.
func ReadPong(env *wsproto.Envelope) (clientUS, serverUS uint64, ok bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessagePong {
		return 0, 0, false
	}
	var p wsproto.Pong
	p.Init(t.Bytes, t.Pos)
	return p.ClientTimeUs(), p.ServerTimeUs(), true
}
