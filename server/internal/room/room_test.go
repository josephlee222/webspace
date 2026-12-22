package room

import (
	"fmt"
	"log/slog"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

var plaza = Space{Path: "/plaza", MaxUsers: 4, Bounds: protogo.Bounds{Min: [3]float64{-10, -10, -10}, Max: [3]float64{10, 10, 10}}}

func newManager(t *testing.T, opt Options) *Manager {
	t.Helper()
	if opt.TickRate == 0 {
		opt.TickRate = 200 // fast ticks keep tests short
	}
	m := NewManager(slog.New(slog.DiscardHandler), opt)
	t.Cleanup(m.Close)
	return m
}

// fake is a test client that decodes what the room sends.
type fake struct {
	t *testing.T
	*Client
}

func newFake(t *testing.T, key string) *fake {
	return &fake{t, NewClient(key, "name-"+key, "https://a.example/"+key+".glb", 0)}
}

// next returns the next frame of type want, skipping others (snapshots).
func (f *fake) next(want wsproto.Message) *wsproto.Envelope {
	f.t.Helper()
	deadline := time.After(2 * time.Second)
	for {
		select {
		case frame := <-f.Out():
			env, err := protogo.Decode(frame)
			if err != nil {
				f.t.Fatal(err)
			}
			if env.MessageType() == want {
				return env
			}
		case <-deadline:
			f.t.Fatalf("%s: no %v frame", f.Key, wsproto.EnumNamesMessage[want])
		}
	}
}

func join(t *testing.T, m *Manager, sp Space, f *fake) (*Room, protogo.Welcome) {
	t.Helper()
	r, err := m.Join(sp, f.Client)
	if err != nil {
		t.Fatal(err)
	}
	w, ok := protogo.ReadWelcome(f.next(wsproto.MessageWelcome))
	if !ok {
		t.Fatal("bad welcome")
	}
	return r, w
}

func TestJoinWelcomeAndJoinBroadcast(t *testing.T) {
	m := newManager(t, Options{})
	a, b := newFake(t, "a"), newFake(t, "b")
	r, wa := join(t, m, plaza, a)
	if wa.YourID == 0 || wa.Instance != 1 || wa.TickRate != 200 || wa.Bounds != plaza.Bounds || len(wa.Users) != 1 {
		t.Fatalf("welcome a %+v", wa)
	}
	r.Input(a.Client, protogo.Input{Seq: 5, State: protogo.Avatar{ID: 999, Pos: [3]uint16{1, 2, 3}}})

	_, wb := join(t, m, plaza, b)
	if len(wb.Users) != 2 || wb.Users[0].Name != "name-a" || wb.Users[1].ID != wb.YourID {
		t.Fatalf("welcome b users %+v", wb.Users)
	}
	// b's first view already has a's avatar, with the id the room gave a.
	if len(wb.Snapshot.Avatars) != 1 || wb.Snapshot.Avatars[0].ID != wa.YourID || wb.Snapshot.Avatars[0].Pos != [3]uint16{1, 2, 3} {
		t.Fatalf("welcome b snapshot %+v", wb.Snapshot)
	}
	u, ok := protogo.ReadJoin(a.next(wsproto.MessageJoin))
	if !ok || u.ID != wb.YourID || u.Key != "b" {
		t.Fatalf("join seen by a: %+v", u)
	}
}

func TestSnapshotsCarryOthersAndAck(t *testing.T) {
	m := newManager(t, Options{})
	a, b := newFake(t, "a"), newFake(t, "b")
	r, wa := join(t, m, plaza, a)
	_, wb := join(t, m, plaza, b)
	r.Input(a.Client, protogo.Input{Seq: 7, State: protogo.Avatar{Pos: [3]uint16{4, 5, 6}}})
	r.Input(b.Client, protogo.Input{Seq: 3, State: protogo.Avatar{Pos: [3]uint16{9, 9, 9}}})
	for {
		s, _ := protogo.ReadSnapshot(a.next(wsproto.MessageSnapshot))
		if s.LastInputSeq != 7 || len(s.Avatars) == 0 {
			continue // ticks before the inputs landed
		}
		if len(s.Avatars) != 1 || s.Avatars[0].ID != wb.YourID || s.Avatars[0].Pos != [3]uint16{9, 9, 9} {
			t.Fatalf("a's snapshot %+v", s)
		}
		break
	}
	_ = wa
}

func TestLeaveBroadcastAndIdleClose(t *testing.T) {
	m := newManager(t, Options{IdleClose: 30 * time.Millisecond})
	a, b := newFake(t, "a"), newFake(t, "b")
	r, _ := join(t, m, plaza, a)
	_, wb := join(t, m, plaza, b)
	r.Leave(b.Client)
	<-b.Done()
	if id, ok := protogo.ReadLeave(a.next(wsproto.MessageLeave)); !ok || id != wb.YourID {
		t.Fatalf("leave %d", id)
	}
	r.Leave(b.Client) // twice is harmless
	r.Leave(a.Client)
	waitFor(t, func() bool { return len(m.Rooms()) == 0 })

	// A join after the close opens a fresh instance 1.
	c := newFake(t, "c")
	r2, wc := join(t, m, plaza, c)
	if r2 == r || wc.Instance != 1 {
		t.Fatalf("expected a new room, instance %d", wc.Instance)
	}
}

func TestFullRoomOpensSecondInstance(t *testing.T) {
	m := newManager(t, Options{})
	sp := plaza
	sp.MaxUsers = 2
	var insts []uint16
	var rooms []*Room
	var fakes []*fake
	for i := range 5 {
		f := newFake(t, fmt.Sprint(i))
		r, w := join(t, m, sp, f)
		insts = append(insts, w.Instance)
		rooms = append(rooms, r)
		fakes = append(fakes, f)
	}
	if fmt.Sprint(insts) != "[1 1 2 2 3]" {
		t.Fatalf("instances %v", insts)
	}
	// A seat freed in instance 1 is reused before instance 3 fills.
	rooms[0].Leave(fakes[0].Client)
	<-fakes[0].Done()
	waitFor(t, func() bool {
		for _, s := range m.Rooms() {
			if s.Instance == 1 && s.Users == 1 {
				return true
			}
		}
		return false
	})
	if _, w := join(t, m, sp, newFake(t, "late")); w.Instance != 1 {
		t.Fatalf("late joiner went to instance %d", w.Instance)
	}
}

func TestSameKeyReplacesOldConnection(t *testing.T) {
	m := newManager(t, Options{})
	old, fresh := newFake(t, "k"), newFake(t, "k")
	join(t, m, plaza, old)
	_, w := join(t, m, plaza, fresh)
	reason, _, ok := protogo.ReadKick(old.next(wsproto.MessageKick))
	if !ok || reason != wsproto.KickReasonReplaced {
		t.Fatalf("kick %v", reason)
	}
	<-old.Done()
	if len(w.Users) != 1 {
		t.Fatalf("users after replace %+v", w.Users)
	}
}

func TestChatAndEmote(t *testing.T) {
	m := newManager(t, Options{})
	a, b := newFake(t, "a"), newFake(t, "b")
	r, wa := join(t, m, plaza, a)
	join(t, m, plaza, b)
	r.Chat(a.Client, "hello")
	for _, f := range []*fake{a, b} { // the sender gets its own line back
		from, text, ok := protogo.ReadChat(f.next(wsproto.MessageChat))
		if !ok || from != wa.YourID || text != "hello" {
			t.Fatalf("%s chat %d %q", f.Key, from, text)
		}
	}
	r.Chat(a.Client, strings.Repeat("x", contract.MaxChatRunes+1))
	if code, _, ok := protogo.ReadError(a.next(wsproto.MessageError)); !ok || code != wsproto.ErrorCodeTooLong {
		t.Fatalf("error %v", code)
	}
	r.Emote(a.Client, 3)
	if from, id, ok := protogo.ReadEmote(b.next(wsproto.MessageEmote)); !ok || from != wa.YourID || id != 3 {
		t.Fatalf("emote %d %d", from, id)
	}
}

func TestChatIsCleaned(t *testing.T) {
	m := newManager(t, Options{})
	a, b := newFake(t, "a"), newFake(t, "b")
	r, _ := join(t, m, plaza, a)
	join(t, m, plaza, b)
	// Control and direction characters go, stacked marks are capped and
	// text that is nothing but those is refused.
	r.Chat(a.Client, " hi\u202E\x1b"+strings.Repeat("\u0301", 40)+" ")
	if _, text, ok := protogo.ReadChat(b.next(wsproto.MessageChat)); !ok || text != "hi\u0301\u0301\u0301" {
		t.Fatalf("cleaned chat %q", text)
	}
	a.next(wsproto.MessageChat)
	r.Chat(a.Client, "\u202E\x00")
	if code, _, ok := protogo.ReadError(a.next(wsproto.MessageError)); !ok || code != wsproto.ErrorCodeTooLong {
		t.Fatalf("empty chat error %v", code)
	}
}

func TestSlowClientIsDroppedNotBlocking(t *testing.T) {
	m := newManager(t, Options{})
	slow := &fake{t, NewClient("slow", "s", "", 4)} // never read
	fast := newFake(t, "fast")
	r, _ := join(t, m, plaza, slow)
	join(t, m, plaza, fast)
	go func() {
		for range fast.Out() {
		}
	}()
	// Snapshots alone never drop anyone; reliable frames to a full queue do.
	time.Sleep(50 * time.Millisecond)
	for range 8 {
		r.Chat(fast.Client, "spam")
	}
	select {
	case <-slow.Done():
	case <-time.After(2 * time.Second):
		t.Fatal("slow client not dropped")
	}
}

func TestCloseKicksEveryone(t *testing.T) {
	m := NewManager(slog.New(slog.DiscardHandler), Options{TickRate: 200})
	a := newFake(t, "a")
	join(t, m, plaza, a)
	m.Close()
	reason, _, ok := protogo.ReadKick(a.next(wsproto.MessageKick))
	if !ok || reason != wsproto.KickReasonServerShutdown {
		t.Fatalf("kick %v", reason)
	}
	if _, err := m.Join(plaza, newFake(t, "b").Client); err != ErrClosed {
		t.Fatalf("join after close: %v", err)
	}
}

func TestManyClientsConcurrently(t *testing.T) {
	m := newManager(t, Options{})
	sp := plaza
	sp.MaxUsers = 16
	var wg sync.WaitGroup
	for i := range 64 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			c := NewClient(fmt.Sprint(i), "n", "", 0)
			r, err := m.Join(sp, c)
			if err != nil {
				t.Error(err)
				return
			}
			go func() {
				for range c.Out() {
				}
			}()
			for s := range 10 {
				r.Input(c, protogo.Input{Seq: uint32(s)})
			}
			r.Leave(c)
		}()
	}
	wg.Wait()
	waitFor(t, func() bool {
		total := 0
		for _, s := range m.Rooms() {
			total += s.Users
		}
		return total == 0
	})
}

func waitFor(t *testing.T, cond func() bool) {
	t.Helper()
	for range 400 {
		if cond() {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatal("condition not met")
}

func TestTeleportHackIsCorrected(t *testing.T) {
	m := newManager(t, Options{})
	a, b := newFake(t, "a"), newFake(t, "b")
	r, wa := join(t, m, plaza, a)
	_, wb := join(t, m, plaza, b)
	start := protogo.QuantizePos([3]float64{0, 0, 0}, plaza.Bounds)
	r.Input(a.Client, protogo.Input{Seq: 1, State: protogo.Avatar{Pos: start}})
	far := protogo.QuantizePos([3]float64{9, 0, 9}, plaza.Bounds) // 12.7 m at once
	r.Input(a.Client, protogo.Input{Seq: 2, State: protogo.Avatar{Pos: far}})
	if code, _, _ := protogo.ReadError(a.next(wsproto.MessageError)); code != wsproto.ErrorCodeInvalidMove {
		t.Fatalf("error %v", code)
	}
	// a gets its own last good state back as a correction ...
	for {
		s, _ := protogo.ReadSnapshot(a.next(wsproto.MessageSnapshot))
		if len(s.Avatars) == 1 && s.Avatars[0].ID == wa.YourID {
			if s.Avatars[0].Pos != start {
				t.Fatalf("correction at %v", s.Avatars[0].Pos)
			}
			break
		}
	}
	// ... and b never sees the jump.
	deadline := time.Now().Add(200 * time.Millisecond)
	for time.Now().Before(deadline) {
		s, _ := protogo.ReadSnapshot(b.next(wsproto.MessageSnapshot))
		for _, av := range s.Avatars {
			if av.ID == wa.YourID && av.Pos == far {
				t.Fatal("b saw the hacked position")
			}
		}
	}
	// A flagged teleport is accepted, and others never see the flag.
	r.Input(a.Client, protogo.Input{Seq: 3, State: protogo.Avatar{Pos: far, Flags: FlagTeleport}})
	for {
		s, _ := protogo.ReadSnapshot(b.next(wsproto.MessageSnapshot))
		if len(s.Avatars) == 1 && s.Avatars[0].Pos == far {
			if s.Avatars[0].Flags != 0 {
				t.Fatalf("flags %d", s.Avatars[0].Flags)
			}
			break
		}
	}
	_ = wb
}

func TestChatFloodIsLimitedThenKicked(t *testing.T) {
	m := newManager(t, Options{})
	a := newFake(t, "a")
	r, _ := join(t, m, plaza, a)
	for range ChatBurst {
		r.Chat(a.Client, "hi")
	}
	r.Chat(a.Client, "one too many")
	if code, _, _ := protogo.ReadError(a.next(wsproto.MessageError)); code != wsproto.ErrorCodeRateLimited {
		t.Fatalf("error %v", code)
	}
	for range MaxStrikes + 5 {
		r.Chat(a.Client, "spam")
	}
	if reason, _, _ := protogo.ReadKick(a.next(wsproto.MessageKick)); reason != wsproto.KickReasonRateLimited {
		t.Fatalf("kick %v", reason)
	}
	<-a.Done()
}

// A phone whose network stopped for seconds delivers its poses all at once.
func TestInputsAfterAStallAreNoFlood(t *testing.T) {
	m := newManager(t, Options{})
	a := newFake(t, "a")
	r, _ := join(t, m, plaza, a)
	for i := range 200 {
		r.Input(a.Client, protogo.Input{Seq: uint32(i + 1)})
	}
	r.Chat(a.Client, "still here")
	a.next(wsproto.MessageChat) // no kick before it
	select {
	case <-a.Done():
		t.Fatal("kicked")
	default:
	}
}

func TestKickAndBan(t *testing.T) {
	m := newManager(t, Options{})
	a, b := newFake(t, "a"), newFake(t, "b")
	_, wa := join(t, m, plaza, a)
	join(t, m, plaza, b)
	m.Kick(plaza.Path, 1, wa.YourID)
	if reason, _, _ := protogo.ReadKick(a.next(wsproto.MessageKick)); reason != wsproto.KickReasonKicked {
		t.Fatalf("kick %v", reason)
	}
	<-a.Done()

	m.Ban("b", time.Hour, false, "", "admin")
	if reason, _, _ := protogo.ReadKick(b.next(wsproto.MessageKick)); reason != wsproto.KickReasonBanned {
		t.Fatalf("ban kick %v", reason)
	}
	<-b.Done()
	if _, err := m.Join(plaza, newFake(t, "b").Client); err != ErrBanned {
		t.Fatalf("banned join: %v", err)
	}
	m.Unban("b")
	join(t, m, plaza, newFake(t, "b"))

	// Timed bans run out.
	now := time.Now()
	m.now = func() time.Time { return now }
	m.Ban("c", time.Minute, false, "", "admin")
	if !m.Banned("c") {
		t.Fatal("not banned")
	}
	now = now.Add(2 * time.Minute)
	if m.Banned("c") {
		t.Fatal("ban did not expire")
	}
}

// A ban with its address keeps a new key from that address out too, ends
// with the key ban, and Unban lifts both.
func TestBanWithAddress(t *testing.T) {
	m := newManager(t, Options{})
	a := newFake(t, "a")
	a.Client.Addr = "198.51.100.7"
	join(t, m, plaza, a)
	if got, _ := m.Ban("a", time.Hour, true, "spam", "admin"); got.Address != "198.51.100.7" || got.Reason != "spam" {
		t.Fatalf("Ban returned address %q", got)
	}
	<-a.Done()
	other := newFake(t, "other")
	other.Client.Addr = "198.51.100.7"
	if _, err := m.Join(plaza, other.Client); err != ErrBanned {
		t.Fatalf("new key from the banned address: %v, want ErrBanned", err)
	}
	if !m.BannedAddr("198.51.100.7") || m.BannedAddr("203.0.113.9") {
		t.Fatal("BannedAddr wrong")
	}
	if bans := m.Bans(); len(bans) != 1 || bans[0].Address != "198.51.100.7" {
		t.Fatalf("Bans() = %+v, want the key with its address", bans)
	}
	elsewhere := newFake(t, "elsewhere")
	elsewhere.Client.Addr = "203.0.113.9"
	join(t, m, plaza, elsewhere)

	m.Unban("a")
	if m.BannedAddr("198.51.100.7") {
		t.Fatal("Unban left the address banned")
	}
	// Without address, only the key.
	b := newFake(t, "b")
	b.Client.Addr = "198.51.100.8"
	join(t, m, plaza, b)
	if got, _ := m.Ban("b", time.Hour, false, "", "admin"); got.Address != "" || m.BannedAddr("198.51.100.8") {
		t.Fatalf("key-only ban banned the address %q", got.Address)
	}
}

func TestDeltaSnapshotsAfterAck(t *testing.T) {
	m := newManager(t, Options{})
	a, b := newFake(t, "a"), newFake(t, "b")
	r, _ := join(t, m, plaza, a)
	join(t, m, plaza, b)
	pos := protogo.QuantizePos([3]float64{1, 0, 1}, plaza.Bounds)
	r.Input(b.Client, protogo.Input{Seq: 1, State: protogo.Avatar{Pos: pos}})
	var tick uint32
	for {
		s, _ := protogo.ReadSnapshot(a.next(wsproto.MessageSnapshot))
		if len(s.Avatars) == 1 {
			tick = s.Tick
			break
		}
	}
	r.Input(a.Client, protogo.Input{Seq: 1, AckTick: tick, State: protogo.Avatar{}})
	// b stands still: deltas against the ack carry nothing.
	for {
		s, _ := protogo.ReadSnapshot(a.next(wsproto.MessageSnapshot))
		if s.Baseline == tick {
			if len(s.Avatars) != 0 || len(s.Removed) != 0 {
				t.Fatalf("delta %+v", s)
			}
			break
		}
	}
}

func TestDetailsAndBans(t *testing.T) {
	m := newManager(t, Options{})
	if d := m.Details(); len(d) != 0 {
		t.Fatalf("empty manager: %+v", d)
	}
	small := Space{Path: "/small", MaxUsers: 1, Bounds: plaza.Bounds}
	_, wa := join(t, m, small, newFake(t, "a"))
	join(t, m, small, newFake(t, "b")) // full: opens instance 2
	join(t, m, plaza, newFake(t, "c"))
	d := m.Details()
	if len(d) != 3 || d[0].Space != "/plaza" || d[1].Space != "/small" || d[1].Instance != 1 || d[2].Instance != 2 {
		t.Fatalf("details order: %+v", d)
	}
	if u := d[1].Users; len(u) != 1 || u[0].ID != wa.YourID || u[0].Key != "a" || u[0].Name != "name-a" {
		t.Fatalf("users: %+v", u)
	}

	now := time.Now()
	m.now = func() time.Time { return now }
	m.Ban("z", time.Minute, false, "", "admin")
	m.Ban("y", 0, false, "", "admin")
	b := m.Bans()
	if len(b) != 2 || b[0].Key != "y" || !b[0].Until.IsZero() || b[1].Key != "z" || !b[1].Until.Equal(now.Add(time.Minute)) {
		t.Fatalf("bans: %+v", b)
	}
	now = now.Add(2 * time.Minute)
	if b := m.Bans(); len(b) != 1 || b[0].Key != "y" {
		t.Fatalf("expired ban listed: %+v", b)
	}
}

func TestDetailsDuringShutdown(t *testing.T) {
	m := newManager(t, Options{})
	join(t, m, plaza, newFake(t, "a"))
	done := make(chan struct{})
	go func() {
		for range 50 {
			m.Details()
		}
		close(done)
	}()
	m.Close()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("Details hung while rooms closed")
	}
}

// A room that stops ticking shows up in Stalled, for /healthz.
func TestStalled(t *testing.T) {
	m := newManager(t, Options{})
	join(t, m, plaza, newFake(t, "a"))
	if s := m.Stalled(); len(s) != 0 {
		t.Fatalf("running room stalled: %v", s)
	}
	// A room whose goroutine is stuck: listed, but never run here.
	stuck := &Room{space: Space{Path: "/farm"}, instance: 2}
	stuck.lastTick.Store(time.Now().Add(-StallAfter - time.Second).UnixNano())
	m.mu.Lock()
	m.rooms["/farm"] = []*Room{stuck}
	m.mu.Unlock()
	s := m.Stalled()
	m.mu.Lock()
	delete(m.rooms, "/farm") // Close must not wait for it
	m.mu.Unlock()
	if len(s) != 1 || s[0] != "/farm#2" {
		t.Fatalf("Stalled = %v, want [/farm#2]", s)
	}
}

// A broadcast reaches every room as a chat line from id 0; Shutdown says it is
// restarting before the kicks.
func TestBroadcastAndShutdownNotice(t *testing.T) {
	m := newManager(t, Options{})
	a, b := newFake(t, "a"), newFake(t, "b")
	join(t, m, plaza, a)
	join(t, m, Space{Path: "/farm", MaxUsers: 8, Bounds: plaza.Bounds}, b)
	if n := m.Broadcast("", "  Server update at 5  "); n != 2 {
		t.Fatalf("broadcast reached %d rooms", n)
	}
	for _, f := range []*fake{a, b} {
		if id, text, _ := protogo.ReadChat(f.next(wsproto.MessageChat)); id != 0 || text != "Server update at 5" {
			t.Fatalf("got %d %q", id, text)
		}
	}
	if n := m.Broadcast("/farm", "farm only"); n != 1 {
		t.Fatalf("space broadcast reached %d rooms", n)
	}
	if m.Broadcast("", "   ") != 0 {
		t.Fatal("an empty broadcast went out")
	}
	if m.Players("/farm") != 1 || m.Players("/nowhere") != 0 {
		t.Fatal("Players")
	}
	done := make(chan struct{})
	go func() { m.Shutdown(200 * time.Millisecond); close(done) }()
	if _, text, _ := protogo.ReadChat(a.next(wsproto.MessageChat)); text != ShutdownMessage {
		t.Fatalf("shutdown notice %q", text)
	}
	if reason, _, _ := protogo.ReadKick(a.next(wsproto.MessageKick)); reason != wsproto.KickReasonServerShutdown {
		t.Fatalf("kick %v", reason)
	}
	<-done
}
