package protogo

import (
	"testing"

	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/server/proto/wsproto"
)

func TestPingRoundTrip(t *testing.T) {
	b := flatbuffers.NewBuilder(64)
	frame := EncodePing(b, 1234567890123)

	env, err := Decode(frame)
	if err != nil {
		t.Fatal(err)
	}
	if env.Version() != wsproto.ProtocolVersionCurrent {
		t.Fatalf("version %v", env.Version())
	}
	if env.MessageType() != wsproto.MessagePing {
		t.Fatalf("type %v", env.MessageType())
	}
	var tbl flatbuffers.Table
	if !env.Message(&tbl) {
		t.Fatal("no message")
	}
	var ping wsproto.Ping
	ping.Init(tbl.Bytes, tbl.Pos)
	if ping.ClientTimeUs() != 1234567890123 {
		t.Fatalf("client time %d", ping.ClientTimeUs())
	}
}

func TestPongRoundTrip(t *testing.T) {
	b := flatbuffers.NewBuilder(64)
	frame := EncodePong(b, 10, 20)
	env, err := Decode(frame)
	if err != nil {
		t.Fatal(err)
	}
	var tbl flatbuffers.Table
	env.Message(&tbl)
	var pong wsproto.Pong
	pong.Init(tbl.Bytes, tbl.Pos)
	if env.MessageType() != wsproto.MessagePong || pong.ClientTimeUs() != 10 || pong.ServerTimeUs() != 20 {
		t.Fatalf("got type %v %d %d", env.MessageType(), pong.ClientTimeUs(), pong.ServerTimeUs())
	}
}

func TestDecodeRejectsForeignFrames(t *testing.T) {
	for _, f := range [][]byte{nil, {1, 2, 3}, []byte("0000XXXXpayload")} {
		if _, err := Decode(f); err == nil {
			t.Errorf("frame %v accepted", f)
		}
	}
}

// Golden bytes shared with the C++ test (proto/cpp/tests/test_roundtrip.cpp)
// prove both sides read each other's encoding.
func TestCrossLanguageGolden(t *testing.T) {
	env, err := Decode(goldenPing)
	if err != nil {
		t.Fatal(err)
	}
	var tbl flatbuffers.Table
	env.Message(&tbl)
	var ping wsproto.Ping
	ping.Init(tbl.Bytes, tbl.Pos)
	if env.MessageType() != wsproto.MessagePing || ping.ClientTimeUs() != 42 {
		t.Fatalf("golden decode: type %v time %d", env.MessageType(), ping.ClientTimeUs())
	}
}

func BenchmarkEncodePing(b *testing.B) {
	bld := flatbuffers.NewBuilder(64)
	b.ReportAllocs()
	for i := 0; i < b.N; i++ {
		EncodePing(bld, uint64(i))
	}
}

func TestCppEncodedPingDecodesInGo(t *testing.T) {
	env, err := Decode(goldenPingCpp)
	if err != nil {
		t.Fatal(err)
	}
	var tbl flatbuffers.Table
	env.Message(&tbl)
	var ping wsproto.Ping
	ping.Init(tbl.Bytes, tbl.Pos)
	if env.MessageType() != wsproto.MessagePing || ping.ClientTimeUs() != 42 {
		t.Fatalf("C++ golden decode: type %v time %d", env.MessageType(), ping.ClientTimeUs())
	}
}
