package protogo

import (
	"math"

	flatbuffers "github.com/google/flatbuffers/go"

	"github.com/josephlee222/webspace/proto/go/wsproto"
)

// Space logic messages (protocol version 3, portals from version 4;
// docs/logic.md).

// LogicInput is a LogicInput table. With HasIndex, Index is the prop set
// item pressed (version 4); older clients never send one.
type LogicInput struct {
	Kind                  wsproto.LogicInputKind
	Target, Button, Value string
	HasIndex              bool
	Index                 uint32
}

// LogicValue is a name and a JSON value.
type LogicValue struct {
	Name, JSON string
}

// LogicPlayer is one player's public variables.
type LogicPlayer struct {
	ID   uint32
	Vars []LogicValue
}

// LogicMachine is a machine's current state.
type LogicMachine struct{ Name, State string }

// LogicTimer is a timer's end on the server clock.
type LogicTimer struct {
	Name    string
	Running bool
	EndUS   uint64
}

// LogicThing is a thing's state.
type LogicThing struct {
	Name        string
	Visible     bool
	HasPos      bool
	Pos         [3]float32
	MoveSeconds float32
	MoveStartUS uint64
	Anim        string
	Loop        bool
	AnimStartUS uint64
}

// LogicLight is a light group's state.
type LogicLight struct {
	Name      string
	On        bool
	Color     string
	HasEnergy bool
	Energy    float32
}

// LogicPane is a pane's state.
type LogicPane struct {
	Name     string
	Visible  bool
	Personal bool
	Data     []LogicValue
}

// LogicPortal is a portal's state (version 4).
type LogicPortal struct {
	Name   string
	Active bool
}

// LogicNpc is an NPC's state (version 4): where it stands or its route
// start, the route it walks from RouteStartUS at Speed, and its latest
// gesture and line.
type LogicNpc struct {
	Name           string
	Visible        bool
	Avatar         string
	Pos            [3]float32
	Yaw            float32
	Route          [][3]float32
	RouteStartUS   uint64
	Speed          float32
	Gesture        string
	GestureStartUS uint64
	Say            string
	SayStartUS     uint64
}

// LogicSetItem is one item of a prop set (version 4): the model it shows
// and its label ("" for none).
type LogicSetItem struct {
	Index        uint32
	Model, Label string
}

// LogicSet is a prop set's items: all of them when Full, else those that
// changed (version 4).
type LogicSet struct {
	Name  string
	Full  bool
	Items []LogicSetItem
}

// LogicState is a LogicState table.
type LogicState struct {
	Full     bool
	Vars     []LogicValue
	Players  []LogicPlayer
	Gone     []uint32
	Machines []LogicMachine
	Timers   []LogicTimer
	Things   []LogicThing
	Lights   []LogicLight
	Panes    []LogicPane
	Paused   bool
	Portals  []LogicPortal // version 4
	Npcs     []LogicNpc    // version 4
	Sets     []LogicSet    // version 4
}

// LogicEffect is a LogicEffect table.
type LogicEffect struct {
	Kind            wsproto.LogicEffectKind
	Text, Name, URL string
}

// EncodeLogicInput builds an Envelope holding a LogicInput.
func EncodeLogicInput(b *flatbuffers.Builder, in LogicInput) []byte {
	b.Reset()
	target, button, value := b.CreateString(in.Target), b.CreateString(in.Button), b.CreateString(in.Value)
	wsproto.LogicInputStart(b)
	wsproto.LogicInputAddKind(b, in.Kind)
	wsproto.LogicInputAddTarget(b, target)
	wsproto.LogicInputAddButton(b, button)
	wsproto.LogicInputAddValue(b, value)
	if in.HasIndex {
		wsproto.LogicInputAddIndex(b, int32(min(in.Index, math.MaxInt32)))
	}
	return finish(b, wsproto.MessageLogicInput, wsproto.LogicInputEnd(b))
}

// ReadLogicInput returns the LogicInput in env.
func ReadLogicInput(env *wsproto.Envelope) (LogicInput, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageLogicInput {
		return LogicInput{}, false
	}
	var in wsproto.LogicInput
	in.Init(t.Bytes, t.Pos)
	out := LogicInput{Kind: in.Kind(), Target: string(in.Target()), Button: string(in.Button()), Value: string(in.Value())}
	if i := in.Index(); i >= 0 {
		out.HasIndex, out.Index = true, uint32(i)
	}
	return out, true
}

// EncodeLogicEffect builds an Envelope holding a LogicEffect.
func EncodeLogicEffect(b *flatbuffers.Builder, e LogicEffect) []byte {
	b.Reset()
	text, name, url := b.CreateString(e.Text), b.CreateString(e.Name), b.CreateString(e.URL)
	wsproto.LogicEffectStart(b)
	wsproto.LogicEffectAddKind(b, e.Kind)
	wsproto.LogicEffectAddText(b, text)
	wsproto.LogicEffectAddName(b, name)
	wsproto.LogicEffectAddUrl(b, url)
	return finish(b, wsproto.MessageLogicEffect, wsproto.LogicEffectEnd(b))
}

// ReadLogicEffect returns the LogicEffect in env.
func ReadLogicEffect(env *wsproto.Envelope) (LogicEffect, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageLogicEffect {
		return LogicEffect{}, false
	}
	var e wsproto.LogicEffect
	e.Init(t.Bytes, t.Pos)
	return LogicEffect{Kind: e.Kind(), Text: string(e.Text()), Name: string(e.Name()), URL: string(e.Url())}, true
}

func offsets(b *flatbuffers.Builder, offs []flatbuffers.UOffsetT) flatbuffers.UOffsetT {
	b.StartVector(4, len(offs), 4)
	for i := len(offs) - 1; i >= 0; i-- {
		b.PrependUOffsetT(offs[i])
	}
	return b.EndVector(len(offs))
}

func logicValues(b *flatbuffers.Builder, vs []LogicValue) flatbuffers.UOffsetT {
	offs := make([]flatbuffers.UOffsetT, len(vs))
	for i, v := range vs {
		name, js := b.CreateString(v.Name), b.CreateString(v.JSON)
		wsproto.LogicValueStart(b)
		wsproto.LogicValueAddName(b, name)
		wsproto.LogicValueAddJson(b, js)
		offs[i] = wsproto.LogicValueEnd(b)
	}
	return offsets(b, offs)
}

// EncodeLogicState builds an Envelope holding a LogicState. Empty lists are
// left out of the buffer.
func EncodeLogicState(b *flatbuffers.Builder, s LogicState) []byte {
	b.Reset()
	var vars, players, gone, machines, timers, things, lights, panes, portals flatbuffers.UOffsetT
	if len(s.Vars) > 0 {
		vars = logicValues(b, s.Vars)
	}
	if len(s.Players) > 0 {
		offs := make([]flatbuffers.UOffsetT, len(s.Players))
		for i, p := range s.Players {
			vs := logicValues(b, p.Vars)
			wsproto.LogicPlayerStart(b)
			wsproto.LogicPlayerAddId(b, p.ID)
			wsproto.LogicPlayerAddVars(b, vs)
			offs[i] = wsproto.LogicPlayerEnd(b)
		}
		players = offsets(b, offs)
	}
	if len(s.Gone) > 0 {
		b.StartVector(4, len(s.Gone), 4)
		for i := len(s.Gone) - 1; i >= 0; i-- {
			b.PrependUint32(s.Gone[i])
		}
		gone = b.EndVector(len(s.Gone))
	}
	if len(s.Machines) > 0 {
		offs := make([]flatbuffers.UOffsetT, len(s.Machines))
		for i, m := range s.Machines {
			name, state := b.CreateString(m.Name), b.CreateString(m.State)
			wsproto.LogicMachineStart(b)
			wsproto.LogicMachineAddName(b, name)
			wsproto.LogicMachineAddState(b, state)
			offs[i] = wsproto.LogicMachineEnd(b)
		}
		machines = offsets(b, offs)
	}
	if len(s.Timers) > 0 {
		offs := make([]flatbuffers.UOffsetT, len(s.Timers))
		for i, t := range s.Timers {
			name := b.CreateString(t.Name)
			wsproto.LogicTimerStart(b)
			wsproto.LogicTimerAddName(b, name)
			wsproto.LogicTimerAddRunning(b, t.Running)
			wsproto.LogicTimerAddEndUs(b, t.EndUS)
			offs[i] = wsproto.LogicTimerEnd(b)
		}
		timers = offsets(b, offs)
	}
	if len(s.Things) > 0 {
		offs := make([]flatbuffers.UOffsetT, len(s.Things))
		for i, t := range s.Things {
			name, anim := b.CreateString(t.Name), b.CreateString(t.Anim)
			wsproto.LogicThingStart(b)
			wsproto.LogicThingAddName(b, name)
			wsproto.LogicThingAddVisible(b, t.Visible)
			wsproto.LogicThingAddHasPos(b, t.HasPos)
			if t.HasPos {
				wsproto.LogicThingAddPos(b, wsproto.CreateVec3(b, t.Pos[0], t.Pos[1], t.Pos[2]))
			}
			wsproto.LogicThingAddMoveSeconds(b, t.MoveSeconds)
			wsproto.LogicThingAddMoveStartUs(b, t.MoveStartUS)
			wsproto.LogicThingAddAnim(b, anim)
			wsproto.LogicThingAddLoop(b, t.Loop)
			wsproto.LogicThingAddAnimStartUs(b, t.AnimStartUS)
			offs[i] = wsproto.LogicThingEnd(b)
		}
		things = offsets(b, offs)
	}
	if len(s.Lights) > 0 {
		offs := make([]flatbuffers.UOffsetT, len(s.Lights))
		for i, l := range s.Lights {
			name, color := b.CreateString(l.Name), b.CreateString(l.Color)
			wsproto.LogicLightStart(b)
			wsproto.LogicLightAddName(b, name)
			wsproto.LogicLightAddOn(b, l.On)
			wsproto.LogicLightAddColor(b, color)
			wsproto.LogicLightAddHasEnergy(b, l.HasEnergy)
			wsproto.LogicLightAddEnergy(b, l.Energy)
			offs[i] = wsproto.LogicLightEnd(b)
		}
		lights = offsets(b, offs)
	}
	if len(s.Panes) > 0 {
		offs := make([]flatbuffers.UOffsetT, len(s.Panes))
		for i, p := range s.Panes {
			name := b.CreateString(p.Name)
			data := logicValues(b, p.Data)
			wsproto.LogicPaneStart(b)
			wsproto.LogicPaneAddName(b, name)
			wsproto.LogicPaneAddVisible(b, p.Visible)
			wsproto.LogicPaneAddPersonal(b, p.Personal)
			wsproto.LogicPaneAddData(b, data)
			offs[i] = wsproto.LogicPaneEnd(b)
		}
		panes = offsets(b, offs)
	}
	if len(s.Portals) > 0 {
		offs := make([]flatbuffers.UOffsetT, len(s.Portals))
		for i, p := range s.Portals {
			name := b.CreateString(p.Name)
			wsproto.LogicPortalStart(b)
			wsproto.LogicPortalAddName(b, name)
			wsproto.LogicPortalAddActive(b, p.Active)
			offs[i] = wsproto.LogicPortalEnd(b)
		}
		portals = offsets(b, offs)
	}
	var npcs flatbuffers.UOffsetT
	if len(s.Npcs) > 0 {
		offs := make([]flatbuffers.UOffsetT, len(s.Npcs))
		for i, n := range s.Npcs {
			name, avatar := b.CreateString(n.Name), b.CreateString(n.Avatar)
			gesture, say := b.CreateString(n.Gesture), b.CreateString(n.Say)
			var route flatbuffers.UOffsetT
			if len(n.Route) > 0 {
				wsproto.LogicNpcStartRouteVector(b, len(n.Route))
				for k := len(n.Route) - 1; k >= 0; k-- {
					wsproto.CreateVec3(b, n.Route[k][0], n.Route[k][1], n.Route[k][2])
				}
				route = b.EndVector(len(n.Route))
			}
			wsproto.LogicNpcStart(b)
			wsproto.LogicNpcAddName(b, name)
			wsproto.LogicNpcAddVisible(b, n.Visible)
			wsproto.LogicNpcAddAvatar(b, avatar)
			wsproto.LogicNpcAddPos(b, wsproto.CreateVec3(b, n.Pos[0], n.Pos[1], n.Pos[2]))
			wsproto.LogicNpcAddYaw(b, n.Yaw)
			if route != 0 {
				wsproto.LogicNpcAddRoute(b, route)
			}
			wsproto.LogicNpcAddRouteStartUs(b, n.RouteStartUS)
			wsproto.LogicNpcAddSpeed(b, n.Speed)
			wsproto.LogicNpcAddGesture(b, gesture)
			wsproto.LogicNpcAddGestureStartUs(b, n.GestureStartUS)
			wsproto.LogicNpcAddSay(b, say)
			wsproto.LogicNpcAddSayStartUs(b, n.SayStartUS)
			offs[i] = wsproto.LogicNpcEnd(b)
		}
		npcs = offsets(b, offs)
	}
	var sets flatbuffers.UOffsetT
	if len(s.Sets) > 0 {
		offs := make([]flatbuffers.UOffsetT, len(s.Sets))
		for i, set := range s.Sets {
			items := make([]flatbuffers.UOffsetT, len(set.Items))
			for k, it := range set.Items {
				model, label := b.CreateString(it.Model), b.CreateString(it.Label)
				wsproto.LogicSetItemStart(b)
				wsproto.LogicSetItemAddIndex(b, it.Index)
				wsproto.LogicSetItemAddModel(b, model)
				wsproto.LogicSetItemAddLabel(b, label)
				items[k] = wsproto.LogicSetItemEnd(b)
			}
			list := offsets(b, items)
			name := b.CreateString(set.Name)
			wsproto.LogicSetStart(b)
			wsproto.LogicSetAddName(b, name)
			wsproto.LogicSetAddFull(b, set.Full)
			if list != 0 {
				wsproto.LogicSetAddItems(b, list)
			}
			offs[i] = wsproto.LogicSetEnd(b)
		}
		sets = offsets(b, offs)
	}
	wsproto.LogicStateStart(b)
	wsproto.LogicStateAddFull(b, s.Full)
	add := func(off flatbuffers.UOffsetT, f func(*flatbuffers.Builder, flatbuffers.UOffsetT)) {
		if off != 0 {
			f(b, off)
		}
	}
	add(vars, wsproto.LogicStateAddVars)
	add(players, wsproto.LogicStateAddPlayers)
	add(gone, wsproto.LogicStateAddGone)
	add(machines, wsproto.LogicStateAddMachines)
	add(timers, wsproto.LogicStateAddTimers)
	add(things, wsproto.LogicStateAddThings)
	add(lights, wsproto.LogicStateAddLights)
	add(panes, wsproto.LogicStateAddPanes)
	add(portals, wsproto.LogicStateAddPortals)
	add(npcs, wsproto.LogicStateAddNpcs)
	add(sets, wsproto.LogicStateAddSets)
	wsproto.LogicStateAddPaused(b, s.Paused)
	return finish(b, wsproto.MessageLogicState, wsproto.LogicStateEnd(b))
}

func readValues(n int, at func(*wsproto.LogicValue, int) bool) []LogicValue {
	var out []LogicValue
	var v wsproto.LogicValue
	for i := range n {
		if at(&v, i) {
			out = append(out, LogicValue{Name: string(v.Name()), JSON: string(v.Json())})
		}
	}
	return out
}

// ReadLogicState returns the LogicState in env.
func ReadLogicState(env *wsproto.Envelope) (LogicState, bool) {
	t, ok := table(env)
	if !ok || env.MessageType() != wsproto.MessageLogicState {
		return LogicState{}, false
	}
	var s wsproto.LogicState
	s.Init(t.Bytes, t.Pos)
	out := LogicState{Full: s.Full(), Paused: s.Paused(), Vars: readValues(s.VarsLength(), s.Vars)}
	var p wsproto.LogicPlayer
	for i := range s.PlayersLength() {
		if s.Players(&p, i) {
			out.Players = append(out.Players, LogicPlayer{ID: p.Id(), Vars: readValues(p.VarsLength(), p.Vars)})
		}
	}
	for i := range s.GoneLength() {
		out.Gone = append(out.Gone, s.Gone(i))
	}
	var m wsproto.LogicMachine
	for i := range s.MachinesLength() {
		if s.Machines(&m, i) {
			out.Machines = append(out.Machines, LogicMachine{Name: string(m.Name()), State: string(m.State())})
		}
	}
	var tm wsproto.LogicTimer
	for i := range s.TimersLength() {
		if s.Timers(&tm, i) {
			out.Timers = append(out.Timers, LogicTimer{Name: string(tm.Name()), Running: tm.Running(), EndUS: tm.EndUs()})
		}
	}
	var th wsproto.LogicThing
	var v wsproto.Vec3
	for i := range s.ThingsLength() {
		if s.Things(&th, i) {
			x := LogicThing{Name: string(th.Name()), Visible: th.Visible(), HasPos: th.HasPos(),
				MoveSeconds: th.MoveSeconds(), MoveStartUS: th.MoveStartUs(), Anim: string(th.Anim()),
				Loop: th.Loop(), AnimStartUS: th.AnimStartUs()}
			if th.Pos(&v) != nil {
				x.Pos = [3]float32{v.X(), v.Y(), v.Z()}
			}
			out.Things = append(out.Things, x)
		}
	}
	var l wsproto.LogicLight
	for i := range s.LightsLength() {
		if s.Lights(&l, i) {
			out.Lights = append(out.Lights, LogicLight{Name: string(l.Name()), On: l.On(), Color: string(l.Color()),
				HasEnergy: l.HasEnergy(), Energy: l.Energy()})
		}
	}
	var pn wsproto.LogicPane
	for i := range s.PanesLength() {
		if s.Panes(&pn, i) {
			out.Panes = append(out.Panes, LogicPane{Name: string(pn.Name()), Visible: pn.Visible(),
				Personal: pn.Personal(), Data: readValues(pn.DataLength(), pn.Data)})
		}
	}
	var pt wsproto.LogicPortal
	for i := range s.PortalsLength() {
		if s.Portals(&pt, i) {
			out.Portals = append(out.Portals, LogicPortal{Name: string(pt.Name()), Active: pt.Active()})
		}
	}
	var np wsproto.LogicNpc
	for i := range s.NpcsLength() {
		if !s.Npcs(&np, i) {
			continue
		}
		x := LogicNpc{Name: string(np.Name()), Visible: np.Visible(), Avatar: string(np.Avatar()), Yaw: np.Yaw(),
			RouteStartUS: np.RouteStartUs(), Speed: np.Speed(), Gesture: string(np.Gesture()),
			GestureStartUS: np.GestureStartUs(), Say: string(np.Say()), SayStartUS: np.SayStartUs()}
		if np.Pos(&v) != nil {
			x.Pos = [3]float32{v.X(), v.Y(), v.Z()}
		}
		for k := range np.RouteLength() {
			if np.Route(&v, k) {
				x.Route = append(x.Route, [3]float32{v.X(), v.Y(), v.Z()})
			}
		}
		out.Npcs = append(out.Npcs, x)
	}
	var st wsproto.LogicSet
	var it wsproto.LogicSetItem
	for i := range s.SetsLength() {
		if !s.Sets(&st, i) {
			continue
		}
		x := LogicSet{Name: string(st.Name()), Full: st.Full()}
		for k := range st.ItemsLength() {
			if st.Items(&it, k) {
				x.Items = append(x.Items, LogicSetItem{Index: it.Index(), Model: string(it.Model()), Label: string(it.Label())})
			}
		}
		out.Sets = append(out.Sets, x)
	}
	return out, true
}
