package protogo

import (
	"encoding/hex"
	"flag"
	"os"
	"reflect"
	"strings"
	"testing"

	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/server/proto/wsproto"
)

var update = flag.Bool("update", false, "rewrite proto/testdata golden files")

const goldenWelcomePath = "../../proto/testdata/golden_welcome.hex"

// goldenWelcome is the fixture behind proto/testdata/golden_welcome.hex. The
// C++ test (proto/cpp/tests/test_messages.cpp) checks the same values.
func goldenWelcome() Welcome {
	return Welcome{
		YourID: 7, TickRate: 20, ServerTimeUS: 1_700_000_000_000_000, Instance: 2, MaxSpeed: 6.5, Protocol: 3,
		Bounds: Bounds{Min: [3]float64{-50, -2, -50}, Max: [3]float64{50, 30, 50}},
		Users: []User{
			{ID: 7, Name: "Ada", AvatarURL: "https://a.example/ada.glb", Key: "k7"},
			{ID: 9, Name: "Bo", AvatarURL: "", Key: "k9"},
		},
		Snapshot: Snapshot{
			Tick: 100, Baseline: 0, LastInputSeq: 3,
			Avatars: []Avatar{
				{ID: 7, Pos: [3]uint16{1, 2, 3}, Vel: [3]int16{-4, 5, -6}, Rot: 0x1234567, Anim: 2, Flags: 1},
				{ID: 9, Pos: [3]uint16{65535, 0, 32768}, Vel: [3]int16{0, 0, 0}, Rot: 7, Anim: 0, Flags: 0},
			},
			Removed: []uint32{4, 5},
		},
	}
}

func decodeOK(t *testing.T, frame []byte) *wsproto.Envelope {
	t.Helper()
	env, err := Decode(frame)
	if err != nil {
		t.Fatal(err)
	}
	want := wsproto.ProtocolVersionCurrent
	if env.MessageType() == wsproto.MessageHello {
		want = wsproto.ProtocolVersionV2 // readable by every version 2 server
	}
	return decodeAt(t, frame, want)
}

// decodeAt decodes a frame written at version v (an older server's golden
// file, or a Hello, which is always V2 so every version 2 server reads it).
func decodeAt(t *testing.T, frame []byte, v wsproto.ProtocolVersion) *wsproto.Envelope {
	t.Helper()
	env, err := Decode(frame)
	if err != nil {
		t.Fatal(err)
	}
	if env.Version() != v {
		t.Fatalf("version %v, want %v", env.Version(), v)
	}
	return env
}

func TestWelcomeRoundTrip(t *testing.T) {
	b := flatbuffers.NewBuilder(256)
	want := goldenWelcome()
	got, ok := ReadWelcome(decodeOK(t, EncodeWelcome(b, want)))
	if !ok || !reflect.DeepEqual(got, want) {
		t.Fatalf("got %+v ok=%v", got, ok)
	}
}

// TestGoldenWelcome reads the Welcome a version 3 server wrote (kept as it
// was: newer readers must still read it).
func TestGoldenWelcome(t *testing.T) {
	raw, err := os.ReadFile(goldenWelcomePath)
	if err != nil {
		t.Fatal(err)
	}
	stored, err := hex.DecodeString(strings.TrimSpace(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	got, ok := ReadWelcome(decodeAt(t, stored, wsproto.ProtocolVersionV3))
	if !ok || !reflect.DeepEqual(got, goldenWelcome()) {
		t.Fatalf("golden file decodes to %+v", got)
	}
}

func TestSnapshotAndInputRoundTrip(t *testing.T) {
	b := flatbuffers.NewBuilder(256)
	snap := goldenWelcome().Snapshot
	got, ok := ReadSnapshot(decodeOK(t, EncodeSnapshot(b, snap)))
	if !ok || !reflect.DeepEqual(got, snap) {
		t.Fatalf("snapshot %+v", got)
	}
	empty, ok := ReadSnapshot(decodeOK(t, EncodeSnapshot(b, Snapshot{Tick: 1})))
	if !ok || empty.Tick != 1 || len(empty.Avatars) != 0 || len(empty.Removed) != 0 {
		t.Fatalf("empty snapshot %+v", empty)
	}
	in := Input{Seq: 11, AckTick: 99, State: snap.Avatars[0]}
	gotIn, ok := ReadInput(decodeOK(t, EncodeInput(b, in)))
	if !ok || gotIn != in {
		t.Fatalf("input %+v", gotIn)
	}
}

func TestSmallMessagesRoundTrip(t *testing.T) {
	b := flatbuffers.NewBuilder(128)
	h := Hello{Name: "Ada", AvatarURL: "u", ClientVersion: "0.4.0", Protocol: 3, Version: wsproto.ProtocolVersionV2}
	if got, ok := ReadHello(decodeOK(t, EncodeHello(b, h))); !ok || got != h {
		t.Errorf("hello %+v", got)
	}
	u := User{ID: 3, Name: "Bo", AvatarURL: "x", Key: "pk"}
	if got, ok := ReadJoin(decodeOK(t, EncodeJoin(b, u))); !ok || got != u {
		t.Errorf("join %+v", got)
	}
	if id, ok := ReadLeave(decodeOK(t, EncodeLeave(b, 12))); !ok || id != 12 {
		t.Errorf("leave %d", id)
	}
	if from, text, ok := ReadChat(decodeOK(t, EncodeChat(b, 4, "héllo"))); !ok || from != 4 || text != "héllo" {
		t.Errorf("chat %d %q", from, text)
	}
	if from, e, ok := ReadEmote(decodeOK(t, EncodeEmote(b, 4, 9))); !ok || from != 4 || e != 9 {
		t.Errorf("emote %d %d", from, e)
	}
	if r, m, ok := ReadKick(decodeOK(t, EncodeKick(b, wsproto.KickReasonBanned, "bye"))); !ok || r != wsproto.KickReasonBanned || m != "bye" {
		t.Errorf("kick %v %q", r, m)
	}
	if c, m, ok := ReadError(decodeOK(t, EncodeError(b, wsproto.ErrorCodeTooLong, "long"))); !ok || c != wsproto.ErrorCodeTooLong || m != "long" {
		t.Errorf("error %v %q", c, m)
	}
}

func TestPingPongReaders(t *testing.T) {
	b := flatbuffers.NewBuilder(64)
	if v, ok := ReadPing(decodeOK(t, EncodePing(b, 77))); !ok || v != 77 {
		t.Errorf("ping %d", v)
	}
	if c, s, ok := ReadPong(decodeOK(t, EncodePong(b, 1, 2))); !ok || c != 1 || s != 2 {
		t.Errorf("pong %d %d", c, s)
	}
}

func TestReadersRejectOtherTypes(t *testing.T) {
	env := decodeOK(t, EncodePing(flatbuffers.NewBuilder(64), 1))
	if _, ok := ReadWelcome(env); ok {
		t.Error("ping read as welcome")
	}
	if _, ok := ReadInput(env); ok {
		t.Error("ping read as input")
	}
	if _, _, ok := ReadChat(env); ok {
		t.Error("ping read as chat")
	}
}

func BenchmarkEncodeSnapshot32(b *testing.B) {
	s := Snapshot{Tick: 1}
	for i := range 32 {
		s.Avatars = append(s.Avatars, Avatar{ID: uint32(i), Pos: [3]uint16{1, 2, 3}, Rot: 5})
	}
	bld := flatbuffers.NewBuilder(2048)
	b.ReportAllocs()
	for b.Loop() {
		EncodeSnapshot(bld, s)
	}
}
