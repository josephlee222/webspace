package protogo

import (
	"errors"

	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// FileIdentifier is the 4-byte FlatBuffers identifier of every Envelope.
const FileIdentifier = "WSP1"

// ErrNotEnvelope is returned for frames that are not a webspace Envelope.
var ErrNotEnvelope = errors.New("protogo: frame is not a webspace envelope")

// EncodePing builds an Envelope holding a Ping. The builder is reset and can
// be reused across calls to avoid allocations on the hot path.
func EncodePing(b *flatbuffers.Builder, clientTimeUS uint64) []byte {
	b.Reset()
	wsproto.PingStart(b)
	wsproto.PingAddClientTimeUs(b, clientTimeUS)
	ping := wsproto.PingEnd(b)
	return finish(b, wsproto.MessagePing, ping)
}

// EncodePong builds an Envelope holding a Pong.
func EncodePong(b *flatbuffers.Builder, clientTimeUS, serverTimeUS uint64) []byte {
	b.Reset()
	wsproto.PongStart(b)
	wsproto.PongAddClientTimeUs(b, clientTimeUS)
	wsproto.PongAddServerTimeUs(b, serverTimeUS)
	pong := wsproto.PongEnd(b)
	return finish(b, wsproto.MessagePong, pong)
}

func finish(b *flatbuffers.Builder, typ wsproto.Message, msg flatbuffers.UOffsetT) []byte {
	return finishVersion(b, wsproto.ProtocolVersionCurrent, typ, msg)
}

func finishVersion(b *flatbuffers.Builder, v wsproto.ProtocolVersion, typ wsproto.Message, msg flatbuffers.UOffsetT) []byte {
	wsproto.EnvelopeStart(b)
	wsproto.EnvelopeAddVersion(b, v)
	wsproto.EnvelopeAddMessageType(b, typ)
	wsproto.EnvelopeAddMessage(b, msg)
	env := wsproto.EnvelopeEnd(b)
	b.FinishWithFileIdentifier(env, []byte(FileIdentifier))
	return b.FinishedBytes()
}

// Decode checks the identifier and returns the Envelope view over frame.
// The view aliases frame; do not modify frame while using it.
func Decode(frame []byte) (*wsproto.Envelope, error) {
	if len(frame) < 8 || string(frame[4:8]) != FileIdentifier {
		return nil, ErrNotEnvelope
	}
	return wsproto.GetRootAsEnvelope(frame, 0), nil
}
