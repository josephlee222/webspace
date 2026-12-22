package room

import (
	"errors"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// Build canvases (0.4.0 M20-B, docs/logic.md "Canvases").

// CanvasProtocol is the first version told about build canvases; older
// apps see the space without them and cannot build.
const CanvasProtocol = uint16(5)

// Build inputs per client: one message carries up to 64 edits, so 30 a
// second is far more than a hand can place, and a burst of 120 covers a
// fill or a paste. Over the budget the edits are refused (the app rolls
// them back) but not counted as strikes: a fast builder is no attacker.
const EditRate, EditBurst = 30, 120

// handleBuild runs a Build input from a version 5 app.
func (r *Room) handleBuild(c *Client, in protogo.LogicInput, now time.Time) {
	if r.engine == nil {
		return
	}
	if !c.editsIn.take(now, EditRate, EditBurst) {
		r.engine.RefuseBuild(c.id, in.Target, in.Seq)
		return
	}
	err := r.engine.Build(c.id, in.Target, in.Seq, in.Edits)
	switch {
	case err == nil, errors.Is(err, logic.ErrPaused):
	case errors.Is(err, logic.ErrTooDetailed):
		r.refused(c, err, now) // an honest builder at the limit: no strike
	default:
		r.strike(c, now, false)
		r.refused(c, err, now)
	}
}

// flushCanvasEdits sends the edits applied since the last tick to every
// version 5 app, one frame for all; every tick, so building feels direct.
// A batch with no edits (refused, or nothing to change) only tells its
// builder's app to roll back, so it goes to that app alone: under load it
// was a third of what every app received.
func (r *Room) flushCanvasEdits() {
	if r.engine == nil {
		return
	}
	batches := r.engine.TakeCanvasBatches()
	if len(batches) == 0 {
		return
	}
	var shared []protogo.LogicCanvasBatch
	var own map[uint32][]protogo.LogicCanvasBatch
	for _, b := range batches {
		x := protogo.LogicCanvasBatch{Canvas: b.Canvas, Rev: b.Rev, By: b.By, Seq: b.Seq, Edits: logic.EncodeEdits(b.Edits)}
		if len(b.Edits) > 0 {
			shared = append(shared, x)
			continue
		}
		if own == nil {
			own = map[uint32][]protogo.LogicCanvasBatch{}
		}
		own[b.By] = append(own[b.By], x)
	}
	var slow []*Client
	if len(shared) > 0 {
		frame := copyFrame(protogo.EncodeLogicCanvasEdits(r.b, shared))
		for _, c := range r.clients {
			if c.Protocol >= CanvasProtocol && !c.Send(frame) {
				slow = append(slow, c)
			}
		}
	}
	for id, list := range own {
		if c := r.byID(id); c != nil && c.Protocol >= CanvasProtocol &&
			!c.Send(copyFrame(protogo.EncodeLogicCanvasEdits(r.b, list))) {
			slow = append(slow, c)
		}
	}
	for _, c := range slow {
		if r.index(c) >= 0 {
			r.remove(c)
		}
	}
}

// canvasProto is canvases as one client sees them (sorted by name), and a
// signature of what differs between clients: who may build and who owns.
func canvasProto(m map[string]logic.CanvasState, keyID string) ([]protogo.LogicCanvas, string) {
	if len(m) == 0 {
		return nil, ""
	}
	out := make([]protogo.LogicCanvas, 0, len(m))
	sig := make([]byte, 0, len(m))
	for _, n := range sortedKeys(m) {
		cs := m[n]
		x := protogo.LogicCanvas{Name: n, Rev: cs.Rev, HasCells: cs.Cells != nil, Cells: cs.Cells,
			Size:     [3]uint8{uint8(cs.Size[0]), uint8(cs.Size[1]), uint8(cs.Size[2])},
			CanBuild: cs.CanBuild(keyID), Mine: keyID != "" && cs.Owner == keyID, Ghost: cs.Ghost, Label: cs.Label,
			Owner: cs.Owner}
		b := byte('0')
		if x.CanBuild {
			b |= 1
		}
		if x.Mine {
			b |= 2
		}
		out = append(out, x)
		sig = append(sig, b)
	}
	return out, string(sig)
}

// SpaceUpdated sends everyone in the space's rooms away to load its new
// build (KickReason.SpaceUpdated; older apps get RoomClosed). Rooms retire
// once empty, so the next visitor opens a room on the new files. It
// reports how many rooms it closed.
func (m *Manager) SpaceUpdated(space string) int {
	m.mu.Lock()
	rooms := append([]*Room(nil), m.rooms[space]...)
	m.mu.Unlock()
	n := 0
	for _, r := range rooms {
		if r.post(event{kind: evClose, reason: wsproto.KickReasonSpaceUpdated, text: "this space was updated"}) {
			n++
		}
	}
	return n
}
