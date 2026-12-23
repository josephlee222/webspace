package room

import (
	"errors"
	"maps"
	"slices"
	"sort"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// LogicProtocol is the first protocol version with logic messages. Older
// clients see the space as it starts.
const LogicProtocol = uint16(wsproto.ProtocolVersionV3)

// PortalProtocol is the first version told about closed portals and NPCs;
// version 3 apps get the same logic without them: every portal stays open and
// NPCs are not there.
const PortalProtocol = uint16(4)

// LogicInput rate per client, like chat: a press a tick at most, with refusals
// counted as strikes.
const LogicRate, LogicBurst = 10, 10

// LogicHz is how often logic changes go out (with every second snapshot at
// 20 Hz). Presses in between share a frame: logic is not motion, and moves
// and timers carry their own start times, so 100 ms more costs nothing a
// visitor sees while it halves the frames in a busy room.
const LogicHz = 10

// logicEvery is how many ticks apart logic frames go out.
func (r *Room) logicEvery() uint32 {
	return uint32(max(r.mgr.opt.TickRate/LogicHz, 1))
}

// LogicLoader loads a space's logic when one of its rooms opens: nil when
// the space has none, problems when its files have any (logic stays off).
type LogicLoader func(spacePath string) (*logic.Program, []string)

// Logic is a LogicInput from c.
func (r *Room) Logic(c *Client, in protogo.LogicInput) {
	r.post(event{kind: evLogic, client: c, logic: in})
}

// LogicStatus describes a room's logic for the admin page: "" (none), "on",
// "on, not saving: ..." (the store would not open), "off: ..." or
// "paused: ...".
func (r *Room) LogicStatus() string {
	s, _ := r.logicStatus.Load().(string)
	return s
}

// LogicDebug is a room's logic as the admin API shows it (the app's debug
// menu): everything, private variables included, so it is only served where
// the admin page is (loopback or the [admin] token).
type LogicDebug struct {
	Status  string         `json:"status"`
	State   map[string]any `json:"state,omitempty"`
	Events  []string       `json:"events"`
	Running bool           `json:"running"`
}

// DebugEvents is how many of the engine's latest events LogicDebug has.
const DebugEvents = 50

func (r *Room) logicDebug() LogicDebug {
	d := LogicDebug{Status: r.LogicStatus(), Events: []string{}}
	if r.engine == nil {
		return d
	}
	d.Running = true
	d.State = r.engine.Debug()
	ev := r.engine.EventLog()
	if len(ev) > DebugEvents {
		ev = ev[len(ev)-DebugEvents:]
	}
	d.Events = ev
	return d
}

// openLogic starts the space's logic engine, if it has one.
func (r *Room) openLogic(now time.Time) {
	r.opened = now
	load := r.mgr.opt.Logic
	if load == nil {
		return
	}
	p, problems := load(r.space.Path)
	if len(problems) > 0 {
		r.mgr.log.Warn("logic off: its files have problems", "space", r.space.Path, "problems", len(problems),
			"first", problems[0])
		r.logicStatus.Store("off: " + problems[0])
		return
	}
	if p == nil {
		return
	}
	path, inst := r.space.Path, r.instance
	status := "on"
	opts := logic.Options{Log: func(msg string) {
		r.mgr.logicErrors.Add(1)
		r.mgr.log.Warn(msg, "space", path, "instance", inst)
	}, Role: func(key string) string { return r.mgr.Role(key).String() }}
	if th := r.mgr.opt.Throwaway; th != nil && p.HasSaved() && th(path) {
		status = "on, a draft: saved data lasts as long as the room"
	} else if reg := r.mgr.opt.Saved; reg != nil && p.HasSaved() {
		link, err := reg.Attach(path, p)
		if err != nil {
			// The room still runs: its saved variables last as long as it.
			status = "on, not saving: " + err.Error()
		} else {
			r.saved, opts.Saved = link, link
		}
	}
	r.engine = logic.NewEngine(p, opts)
	r.engine.Start(0)
	r.logicStatus.Store(status)
}

// roomClock is the time on the logic engine's clock.
func (r *Room) roomClock(now time.Time) time.Duration { return now.Sub(r.opened) }

// handleLogic runs a LogicInput.
func (r *Room) handleLogic(c *Client, in protogo.LogicInput, now time.Time) {
	if in.Kind == wsproto.LogicInputKindBuild && c.Protocol >= CanvasProtocol {
		r.handleBuild(c, in, now)
		return
	}
	if !c.logicIn.take(now, LogicRate, LogicBurst) {
		r.strike(c, now, true)
		return
	}
	if r.engine == nil {
		return // a space without logic: nothing to press
	}
	var err error
	switch in.Kind {
	case wsproto.LogicInputKindInteract:
		index := -1
		if in.HasIndex && c.Protocol >= PortalProtocol {
			index = int(min(in.Index, uint32(logic.MaxAllItems)))
		}
		err = r.engine.Interact(c.id, in.Target, index)
	case wsproto.LogicInputKindPaneButton:
		err = r.engine.PaneButton(c.id, in.Target, in.Button, in.Value)
	default:
		err = logic.ErrBadInput
	}
	if err == nil || errors.Is(err, logic.ErrPaused) {
		return // what changed goes out with the next tick, one frame for all presses
	}
	// A refused press: an honest app at the edge of a range, or a made-up
	// target. Either way it counts, so a flood ends in a kick.
	r.strike(c, now, false)
	r.refused(c, err, now)
}

// refused tells the app why the room said no, once a second at most.
func (r *Room) refused(c *Client, err error, now time.Time) {
	if now.Sub(c.lastError) < time.Second {
		return
	}
	c.lastError = now
	msg := "not allowed"
	switch {
	case errors.Is(err, logic.ErrTooFar):
		msg = "too far away"
	case errors.Is(err, logic.ErrTooDetailed):
		msg = "too detailed"
	}
	r.reliable(c, protogo.EncodeError(r.b, wsproto.ErrorCodeNotAllowed, msg))
}

// sendFullLogic gives a joining client everything, after its Welcome.
func (r *Room) sendFullLogic(c *Client) bool {
	if r.engine == nil || c.Protocol < LogicProtocol {
		return true
	}
	full := r.engine.Full(c.id)
	st := r.toProto(full, c.id)
	if c.Protocol < PortalProtocol {
		st.Portals, st.Npcs, st.Sets = nil, nil, nil
	}
	if c.Protocol >= CanvasProtocol {
		st.Canvases, _ = canvasProto(full.Canvases, c.keyID)
	}
	st.Full = true
	for i := range st.Sets {
		st.Sets[i].Full = true
	}
	st.Paused = r.engine.Paused() != ""
	return r.reliable(c, protogo.EncodeLogicState(r.b, st))
}

// flushLogic sends what changed since the last flush, and any effects, to
// the clients that speak logic. Called after a snapshot LogicHz times a
// second: presses in between share one frame.
func (r *Room) flushLogic() {
	if r.engine == nil {
		return
	}
	ch := r.engine.TakeChanges()
	effects := r.engine.TakeEffects()
	paused := r.engine.Paused()
	if paused != "" && !r.logicPaused {
		r.logicPaused = true
		r.logicStatus.Store("paused: " + paused)
		if ch == nil {
			ch = &logic.Changes{}
		}
	}
	if ch != nil {
		r.sendChanges(ch)
	}
	for _, ef := range effects {
		frame := protogo.EncodeLogicEffect(r.b, protogo.LogicEffect{Kind: effectKind(ef.Kind), Text: ef.Text,
			Name: ef.Name, URL: ef.URL})
		if ef.To != 0 {
			for _, c := range r.clients {
				if c.id != ef.To {
					continue
				}
				if c.standIn != nil && ef.Kind == "teleport" {
					r.sendStandIn(c, ef.Name, r.mgr.now())
				} else if c.Protocol >= LogicProtocol {
					r.reliable(c, frame)
				}
			}
			continue
		}
		r.broadcastLogic(frame)
	}
}

func (r *Room) sendChanges(ch *logic.Changes) {
	personal, canvases := ch.Personal, ch.Canvases
	ch.Personal, ch.Canvases = nil, nil
	public := r.toProto(ch, 0)
	public.Paused = r.logicPaused
	empty := ch.Empty() && !public.Paused
	// Version 3 apps: the same without portals, NPCs and sets (nothing at
	// all if only those changed).
	old, oldEmpty := public, empty
	if len(public.Portals)+len(public.Npcs)+len(public.Sets) > 0 {
		old.Portals, old.Npcs, old.Sets = nil, nil, nil
		rest := *ch
		rest.Portals, rest.Npcs, rest.Sets = nil, nil, nil
		oldEmpty = rest.Empty() && !old.Paused
	}
	// Frames by what they hold: version, and for version 5 which changed
	// canvases this client may build on or owns (most rooms: one or two).
	frames := map[string][]byte{}
	var slow []*Client
	for _, c := range r.clients {
		if c.Protocol < LogicProtocol {
			continue
		}
		st, none, kind := public, empty, "4"
		switch {
		case c.Protocol < PortalProtocol:
			st, none, kind = old, oldEmpty, "3"
		case c.Protocol >= CanvasProtocol && len(canvases) > 0:
			var sig string
			st.Canvases, sig = canvasProto(canvases, c.keyID)
			none, kind = false, "5"+sig
		}
		mine := personal[c.id]
		if none && len(mine) == 0 {
			continue
		}
		frame := frames[kind]
		if len(mine) > 0 {
			st.Panes = append(append([]protogo.LogicPane(nil), st.Panes...), personalPanes(mine)...)
			frame = copyFrame(protogo.EncodeLogicState(r.b, st))
		} else if frame == nil {
			frame = copyFrame(protogo.EncodeLogicState(r.b, st))
			frames[kind] = frame
		}
		if !c.Send(frame) {
			slow = append(slow, c)
		}
	}
	for _, c := range slow {
		r.remove(c)
	}
}

// broadcastLogic sends a reliable frame to every client that speaks logic.
func (r *Room) broadcastLogic(frame []byte) {
	shared := copyFrame(frame)
	var slow []*Client
	for _, c := range r.clients {
		if c.Protocol >= LogicProtocol && !c.Send(shared) {
			slow = append(slow, c)
		}
	}
	for _, c := range slow {
		r.remove(c)
	}
}

func effectKind(k string) wsproto.LogicEffectKind {
	switch k {
	case "toast":
		return wsproto.LogicEffectKindToast
	case "chat":
		return wsproto.LogicEffectKindChat
	case "sound":
		return wsproto.LogicEffectKindSound
	case "teleport":
		return wsproto.LogicEffectKindTeleport
	case "portal":
		return wsproto.LogicEffectKindPortal
	}
	return wsproto.LogicEffectKindUnknown
}

// serverUS turns a room-clock millisecond into server time (microseconds),
// the clock apps already track through Welcome and Pong.
func (r *Room) serverUS(ms int64) uint64 {
	return uint64(r.opened.UnixMicro() + ms*1000)
}

func jsonOf(v expr.Value) string {
	b, err := v.MarshalJSON()
	if err != nil {
		return "null"
	}
	return string(b)
}

func values(m map[string]expr.Value) []protogo.LogicValue {
	out := make([]protogo.LogicValue, 0, len(m))
	for _, k := range sortedKeys(m) {
		out = append(out, protogo.LogicValue{Name: k, JSON: jsonOf(m[k])})
	}
	return out
}

func sortedKeys[V any](m map[string]V) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

func personalPanes(m map[string]logic.PaneState) []protogo.LogicPane {
	out := make([]protogo.LogicPane, 0, len(m))
	for _, n := range sortedKeys(m) {
		p := m[n]
		out = append(out, protogo.LogicPane{Name: n, Visible: p.Visible, Personal: true, Data: values(p.Data)})
	}
	return out
}

// toProto converts engine state to the wire form, names sorted. forID adds
// that client's personal panes (Full only).
func (r *Room) toProto(ch *logic.Changes, forID uint32) protogo.LogicState {
	st := protogo.LogicState{Vars: values(ch.Vars), Gone: ch.Gone}
	ids := make([]uint32, 0, len(ch.Players))
	for id := range ch.Players {
		ids = append(ids, id)
	}
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	for _, id := range ids {
		st.Players = append(st.Players, protogo.LogicPlayer{ID: id, Vars: values(ch.Players[id])})
	}
	for _, n := range sortedKeys(ch.States) {
		st.Machines = append(st.Machines, protogo.LogicMachine{Name: n, State: ch.States[n]})
	}
	for _, n := range sortedKeys(ch.Timers) {
		t := ch.Timers[n]
		lt := protogo.LogicTimer{Name: n, Running: t.Running}
		if t.Running {
			lt.EndUS = r.serverUS(t.EndMs)
		}
		st.Timers = append(st.Timers, lt)
	}
	for _, n := range sortedKeys(ch.Things) {
		t := ch.Things[n]
		lt := protogo.LogicThing{Name: n, Visible: t.Visible, Anim: t.Anim, Loop: t.Loop}
		if t.Pos != nil {
			lt.HasPos = true
			lt.Pos = [3]float32{float32(t.Pos[0]), float32(t.Pos[1]), float32(t.Pos[2])}
			lt.MoveSeconds = float32(t.MoveSeconds)
			lt.MoveStartUS = r.serverUS(t.MoveStartMs)
		}
		if t.Anim != "" {
			lt.AnimStartUS = r.serverUS(t.AnimStartMs)
		}
		st.Things = append(st.Things, lt)
	}
	for _, n := range sortedKeys(ch.Lights) {
		l := ch.Lights[n]
		ll := protogo.LogicLight{Name: n, On: l.On, Color: l.Color}
		if l.Energy != nil {
			ll.HasEnergy, ll.Energy = true, float32(*l.Energy)
		}
		st.Lights = append(st.Lights, ll)
	}
	for _, n := range sortedKeys(ch.Panes) {
		p := ch.Panes[n]
		st.Panes = append(st.Panes, protogo.LogicPane{Name: n, Visible: p.Visible, Data: values(p.Data)})
	}
	if forID != 0 {
		st.Panes = append(st.Panes, personalPanes(ch.Personal[forID])...)
	}
	for _, n := range sortedKeys(ch.Portals) {
		st.Portals = append(st.Portals, protogo.LogicPortal{Name: n, Active: ch.Portals[n].Active})
	}
	for _, n := range sortedKeys(ch.Npcs) {
		st.Npcs = append(st.Npcs, r.npcProto(n, ch.Npcs[n]))
	}
	for _, n := range sortedKeys(ch.Sets) {
		items := ch.Sets[n]
		set := protogo.LogicSet{Name: n, Items: make([]protogo.LogicSetItem, 0, len(items))}
		for _, i := range slices.Sorted(maps.Keys(items)) {
			set.Items = append(set.Items, protogo.LogicSetItem{Index: uint32(i), Model: items[i].Model, Label: items[i].Label})
		}
		st.Sets = append(st.Sets, set)
	}
	return st
}

func vec32(v [3]float64) [3]float32 { return [3]float32{float32(v[0]), float32(v[1]), float32(v[2])} }

// npcProto is an NPC on the wire: room-clock times become server time.
func (r *Room) npcProto(name string, x logic.NpcState) protogo.LogicNpc {
	out := protogo.LogicNpc{Name: name, Visible: x.Visible, Avatar: x.Avatar, Pos: vec32(x.Pos), Yaw: float32(x.Yaw),
		Speed: float32(x.Speed), Gesture: x.Gesture, Say: x.Say}
	for _, p := range x.Route {
		out.Route = append(out.Route, vec32(p))
	}
	if len(x.Route) > 0 {
		out.RouteStartUS = r.serverUS(x.RouteStartMs)
	}
	if x.Gesture != "" {
		out.GestureStartUS = r.serverUS(x.GestureStartMs)
	}
	if x.Say != "" {
		out.SayStartUS = r.serverUS(x.SayStartMs)
	}
	return out
}
