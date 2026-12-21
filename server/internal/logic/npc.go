package logic

import (
	"encoding/json"
	"fmt"
	"io/fs"
	"math"
	"path"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
	"github.com/josephlee222/webspace/server/internal/logic/nav"
)

// NPCs (v0.3 M17, docs/npcs.md): characters in logic.json that rules walk
// around a nav graph, turn, wave and voice. The room keeps where each one
// is going as a route (points, start time, speed); apps play the route on
// the room clock, so nothing goes out per tick.

// Following and leading (metres, seconds).
const (
	DefaultFollowGap = 1.5
	// A leading NPC waits when the one it leads falls this far behind and
	// walks on once they are within LeadResume.
	LeadWait   = 6.0
	LeadResume = 3.0
	// A follower routes again once its player has moved this far.
	FollowMove    = 1.0
	FollowEvery   = time.Second
	MaxWander     = 30.0
	DefaultWander = 4.0
	// A wanderer stands this long between walks.
	WanderRestMin, WanderRestMax = 2.0, 6.0
	// npc_face turns less than this (degrees) are not sent.
	FaceSame = 5.0
	// A gesture asked for again within this time keeps playing.
	GestureHold = 2 * time.Second
	// Height difference within which a visitor counts as in the way.
	politeHeight = 1.5
	// Routes cut at nav.MaxRoute points carry on at most this many times.
	maxLegs = 16
)

var avatarRE = regexp.MustCompile(`^` + contract.AvatarPattern + `$`)

// checkAvatar checks an NPC's avatar or model reference.
func checkAvatar(ps *problems, label, ref string, model bool) {
	if !model && strings.HasPrefix(ref, "builtin:") {
		if !avatarRE.MatchString(ref) {
			ps.addf("%s %q must be builtin:<id> (lowercase letters, digits, _ and -)", label, ref)
		}
		return
	}
	checkRelative(ps, label, ref)
	ext := strings.ToLower(path.Ext(ref))
	if model && ext != ".glb" {
		ps.addf("%s %q must be a .glb file", label, ref)
	} else if !model && ext != ".vrm" && ext != ".glb" {
		ps.addf("%s %q must be builtin:<id>, or a .vrm or .glb file", label, ref)
	}
}

func checkNpcs(p *Public, file string, ps *problems) {
	if len(p.Npcs) > contract.MaxNpcs {
		ps.addf("%s: more than %d npcs", file, contract.MaxNpcs)
	}
	for _, n := range sortedKeys(p.Npcs) {
		label := file + ": npcs." + n
		d := p.Npcs[n]
		checkName(ps, label, n)
		if _, clash := p.Interactables[n]; clash {
			ps.addf("%s: an interactable has the same name (interact targets must differ)", label)
		}
		if len([]rune(d.Name)) > contract.MaxNameLen {
			ps.addf("%s.name is longer than %d characters", label, contract.MaxNameLen)
		}
		if d.Avatar != "" && d.Model != "" {
			ps.addf("%s: give avatar (a person) or model (a creature), not both", label)
		}
		if d.Avatar != "" {
			checkAvatar(ps, label+".avatar", d.Avatar, false)
		}
		if d.Model != "" {
			checkAvatar(ps, label+".model", d.Model, true)
		}
		if !finite(d.At[0], d.At[1], d.At[2], d.Yaw, d.Speed, d.Range, d.Notice) {
			ps.addf("%s: at, yaw, speed, range and notice must be numbers", label)
		}
		if d.Speed < 0 || d.Speed > contract.MaxNpcSpeed {
			ps.addf("%s.speed must be 0 to %g m/s", label, contract.MaxNpcSpeed)
		}
		if d.Range < 0 || d.Range > contract.MaxInteractRange {
			ps.addf("%s.range must be 0 to %g m", label, contract.MaxInteractRange)
		}
		if d.Notice < 0 || d.Notice > contract.MaxNpcNotice {
			ps.addf("%s.notice must be 0 to %g m", label, contract.MaxNpcNotice)
		}
		if len([]rune(d.Prompt)) > contract.MaxPromptLen {
			ps.addf("%s.prompt is longer than %d characters", label, contract.MaxPromptLen)
		}
	}
}

// loadNav reads logic.json "nav": a graph, or a file under logic/ with one.
func (p *Program) loadNav(fsys fs.FS, file string, ps *problems) {
	raw := p.Public.Nav
	if len(raw) == 0 || string(raw) == "null" {
		return
	}
	label := file + ": nav"
	var ref string
	if json.Unmarshal(raw, &ref) == nil {
		clean := path.Clean(ref)
		if path.Dir(clean) != RulesDir || !strings.HasSuffix(clean, ".json") || path.Base(clean) == RulesFile {
			ps.addf("%s %q must be a .json file in logic/ (the server keeps it to itself)", label, ref)
			return
		}
		data, err := readFile(fsys, clean)
		if err != nil {
			ps.addf("%s: %s: %v", label, clean, err)
			return
		}
		raw, label = data, clean
	}
	var g NavGraph
	if err := strictJSON(raw, &g); err != nil {
		ps.addf("%s: %v", label, err)
		return
	}
	points := make([]nav.Vec, len(g.Points))
	copy(points, g.Points)
	graph, err := nav.New(points, g.Links)
	if err != nil {
		ps.addf("%s: %v", label, err)
		return
	}
	p.nav = graph
}

// NavPoints is the size of the space's nav graph (0 without one).
func (p *Program) NavPoints() int { return p.nav.Len() }

// NpcState is where an NPC is and what it does, as apps draw it. Times are
// on the room clock.
type NpcState struct {
	Visible bool   `json:"visible"`
	Avatar  string `json:"avatar,omitempty"` // "" = logic.json's
	// Pos is where it stands, or where its route starts; it walks Route
	// (the points after Pos) from RouteStartMs at Speed.
	Pos            [3]float64   `json:"pos"`
	Yaw            float64      `json:"yaw"`
	Route          [][3]float64 `json:"route,omitempty"`
	RouteStartMs   int64        `json:"route_start_ms,omitempty"`
	Speed          float64      `json:"speed,omitempty"`
	Gesture        string       `json:"gesture,omitempty"`
	GestureStartMs int64        `json:"gesture_start_ms,omitempty"`
	Say            string       `json:"say,omitempty"`
	SayStartMs     int64        `json:"say_start_ms,omitempty"`
}

type npcMode uint8

const (
	npcIdle npcMode = iota
	npcGo
	npcFollow
	npcLead
	npcWander
)

func (m npcMode) String() string {
	return [...]string{"idle", "go", "follow", "lead", "wander"}[m]
}

type npc struct {
	name  string
	def   *Npc
	st    NpcState
	speed float64 // this walk's
	mode  npcMode
	dest  [3]float64 // go, lead
	who   uint32     // follow, lead
	gap   float64    // follow
	// held: stopped for a visitor in the way, or a lead waiting; rest is
	// the route still to walk.
	held bool
	rest [][3]float64
	face *float64 // npc_face while walking: the way to face on arrival
	legs int
	near map[uint32]bool
	// wander
	home       [3]float64
	radius     float64
	nextWander time.Duration
	// follow
	seen      [3]float64
	nextCheck time.Duration
}

func (e *Engine) initNpcs() {
	e.npcs = map[string]*npc{}
	for _, n := range sortedKeys(e.p.Public.Npcs) {
		d := e.p.Public.Npcs[n]
		x := &npc{name: n, def: &d, near: map[uint32]bool{}}
		x.st = NpcState{Visible: d.Visible == nil || *d.Visible, Pos: d.At, Yaw: d.Yaw}
		e.npcs[n] = x
		e.npcOrder = append(e.npcOrder, x)
	}
}

func (x *npc) baseSpeed() float64 {
	if x.def.Speed > 0 {
		return x.def.Speed
	}
	return contract.DefaultNpcSpeed
}

// walking reports whether it is on a route (not held).
func (x *npc) walking() bool { return len(x.st.Route) > 0 }

// busy: walking or held on the way somewhere (wait_arrive waits for it).
func (x *npc) busy() bool { return x.walking() || x.held }

// at is where the NPC is at room time now, which way it faces, how many
// route points it has passed and whether the route is done.
func (x *npc) at(now time.Duration) (pos [3]float64, yaw float64, passed int, done bool) {
	return walkAt(x.st.Pos, x.st.Yaw, x.st.Route, x.st.Speed, now-time.Duration(x.st.RouteStartMs)*time.Millisecond)
}

// walkAt plays a route: from pos through route at speed for t.
func walkAt(pos [3]float64, yaw float64, route [][3]float64, speed float64, t time.Duration) ([3]float64,
	float64, int, bool) {
	if len(route) == 0 {
		return pos, yaw, 0, true
	}
	left := math.Max(0, t.Seconds()) * math.Max(speed, 0.01)
	from := pos
	for i, to := range route {
		d := dist(from, to)
		if d > 1e-9 {
			yaw = heading(from, to)
		}
		if left < d {
			k := left / d
			return [3]float64{from[0] + (to[0]-from[0])*k, from[1] + (to[1]-from[1])*k, from[2] + (to[2]-from[2])*k},
				yaw, i, false
		}
		left -= d
		from = to
	}
	return from, yaw, len(route), true
}

// heading is the yaw (degrees, 0 towards -Z) looking from a to b.
func heading(a, b [3]float64) float64 {
	dx, dz := b[0]-a[0], b[2]-a[2]
	if dx*dx+dz*dz < 1e-12 {
		return 0
	}
	return normYaw(math.Atan2(-dx, -dz) * 180 / math.Pi)
}

// normYaw is a yaw in degrees within (-180, 180], to the hundredth.
func normYaw(v float64) float64 {
	v = round2(math.Mod(v, 360))
	if v <= -180 {
		v += 360
	} else if v > 180 {
		v -= 360
	}
	return v
}

func round2(v float64) float64 { return math.Round(v*100) / 100 }

func flat(a, b [3]float64) float64 { return math.Hypot(a[0]-b[0], a[2]-b[2]) }

// settle makes where the NPC is now its standing point.
func (e *Engine) settle(x *npc) {
	pos, yaw, _, _ := x.at(e.now)
	x.st.Pos = roundVec(pos)
	x.st.Yaw = yaw
	x.st.Route = nil
	x.held, x.rest = false, nil
	e.d.npcs[x.name] = true
}

func roundVec(v [3]float64) [3]float64 {
	return [3]float64{round2(v[0]), round2(v[1]), round2(v[2])}
}

// walkTo starts a route from where the NPC is to `to`.
func (e *Engine) walkTo(x *npc, to [3]float64, speed float64) error {
	e.settle(x)
	route, err := e.p.nav.Route(x.st.Pos, to)
	if err != nil {
		return fmt.Errorf("%s: %v", x.name, err)
	}
	for i := range route {
		route[i] = roundVec(route[i])
	}
	x.speed = speed
	if len(route) < 2 || (len(route) == 2 && dist(route[0], route[1]) < 0.01) {
		e.arrive(x)
		return nil
	}
	x.st.Route = route[1:]
	x.st.RouteStartMs = ms(e.now)
	x.st.Speed = speed
	return nil
}

// stopAll ends whatever the NPC was doing.
func (e *Engine) stopNpc(x *npc) {
	e.settle(x)
	x.mode, x.who, x.face, x.legs = npcIdle, 0, nil, 0
}

// arrive: the route is walked.
func (e *Engine) arrive(x *npc) {
	e.settle(x)
	if x.face != nil {
		x.st.Yaw = *x.face
		x.face = nil
	}
	switch x.mode {
	case npcGo, npcLead:
		if flat(x.st.Pos, x.dest) > 0.05 && x.legs < maxLegs {
			x.legs++ // a route cut at nav.MaxRoute points: carry on
			if e.walkTo(x, x.dest, x.speed) == nil && x.busy() {
				return
			}
		}
		who := uint32(0)
		if x.mode == npcLead {
			who = x.who
		}
		x.mode, x.legs = npcIdle, 0
		e.queue = append(e.queue, event{kind: "npc.arrived", npc: x.name, who: who})
	case npcWander:
		x.nextWander = e.now + time.Duration((WanderRestMin+e.rng.Float64()*(WanderRestMax-WanderRestMin))*
			float64(time.Second))
	}
}

// hold stops a walking NPC where it is, keeping the rest of its route.
func (e *Engine) hold(x *npc) {
	pos, yaw, passed, _ := x.at(e.now)
	rest := append([][3]float64(nil), x.st.Route[passed:]...)
	x.st.Pos, x.st.Yaw, x.st.Route = roundVec(pos), yaw, nil
	x.held, x.rest = true, rest
	e.d.npcs[x.name] = true
}

// resume walks on after a hold.
func (e *Engine) resume(x *npc) {
	x.held = false
	x.st.Route, x.rest = x.rest, nil
	x.st.RouteStartMs = ms(e.now)
	x.st.Speed = x.speed
	e.d.npcs[x.name] = true
	if len(x.st.Route) == 0 {
		e.arrive(x)
	}
}

// inWay reports whether a visitor stands within PoliteGap of the next
// PoliteGap of the NPC's way (from pos towards next).
func (e *Engine) inWay(pos, next [3]float64, skip uint32) bool {
	d := flat(pos, next)
	if d < 1e-6 {
		return false
	}
	k := math.Min(PoliteGap, d) / d
	ahead := [3]float64{pos[0] + (next[0]-pos[0])*k, pos[1], pos[2] + (next[2]-pos[2])*k}
	for _, pl := range e.players {
		if !pl.hasPos || pl.id == skip || math.Abs(pl.pos[1]-pos[1]) > politeHeight {
			continue
		}
		if flat(pl.pos, ahead) < PoliteGap {
			return true
		}
	}
	return false
}

// updateNpcs looks around for every NPC (NpcHz times a second): arrivals,
// polite stops, following, leading, wandering, near and far.
func (e *Engine) updateNpcs() {
	if len(e.npcOrder) == 0 || e.now < e.npcNext {
		return
	}
	e.npcNext = e.now + time.Second/NpcHz
	for _, x := range e.npcOrder {
		e.updateNpc(x)
	}
	e.drain()
}

func (e *Engine) updateNpc(x *npc) {
	if !x.st.Visible {
		return
	}
	var lead *player
	if x.mode == npcLead || x.mode == npcFollow {
		if lead = e.byID[x.who]; lead == nil {
			e.stopNpc(x) // the one it went with left
			return
		}
	}
	pos, _, passed, done := x.at(e.now)
	switch {
	case x.walking() && done:
		e.arrive(x)
	case x.walking():
		behind := x.mode == npcLead && x.lagging(lead, pos, LeadWait)
		if behind || e.inWay(pos, x.st.Route[passed], x.who) {
			e.hold(x)
		}
	case x.held:
		next := x.st.Pos
		if len(x.rest) > 0 {
			next = x.rest[0]
		}
		waiting := x.mode == npcLead && x.lagging(lead, pos, LeadResume)
		if !waiting && !e.inWay(pos, next, x.who) {
			e.resume(x)
		}
	}
	switch x.mode {
	case npcFollow:
		e.follow(x, lead)
	case npcWander:
		if !x.busy() && e.now >= x.nextWander {
			e.wander(x)
		}
	}
	if x.def.Notice > 0 {
		e.noticeNpc(x, pos)
	}
}

// lagging: the player being led is more than `gap` away and no nearer
// the destination than the NPC (a player who ran ahead is not waited for).
func (x *npc) lagging(pl *player, pos [3]float64, gap float64) bool {
	return pl.hasPos && flat(pl.pos, pos) > gap && flat(pl.pos, x.dest) > flat(pos, x.dest)
}

// follow routes again towards the player once they have moved on.
func (e *Engine) follow(x *npc, pl *player) {
	if !pl.hasPos || e.now < x.nextCheck {
		return
	}
	x.nextCheck = e.now + FollowEvery
	pos, _, _, _ := x.at(e.now)
	if flat(pl.pos, x.seen) < FollowMove && x.busy() {
		return
	}
	if flat(pl.pos, pos) <= x.gap+0.25 {
		if x.walking() {
			e.settle(x)
		}
		return
	}
	x.seen = pl.pos
	route, err := e.p.nav.Route(pos, pl.pos)
	if err != nil {
		return
	}
	to := cutEnd(route, x.gap)
	_ = e.walkTo(x, to, x.speed)
}

// cutEnd is the point `gap` metres before the end of a route.
func cutEnd(route [][3]float64, gap float64) [3]float64 {
	for i := len(route) - 1; i > 0; i-- {
		a, b := route[i-1], route[i]
		d := dist(a, b)
		if d >= gap {
			k := (d - gap) / d
			return [3]float64{a[0] + (b[0]-a[0])*k, a[1] + (b[1]-a[1])*k, a[2] + (b[2]-a[2])*k}
		}
		gap -= d
	}
	return route[0]
}

// wander picks somewhere near home: a nav point within the radius that it
// can walk to, else a spot on the circle's floor.
func (e *Engine) wander(x *npc) {
	var to [3]float64
	found := false
	if g := e.p.nav; g.Len() > 0 {
		var near []int
		part := g.Part(g.Nearest(x.st.Pos))
		for i := range g.Len() {
			if g.Part(i) == part && flat(g.Point(i), x.home) <= x.radius {
				near = append(near, i)
			}
		}
		if len(near) > 0 {
			to, found = g.Point(near[e.rng.IntN(len(near))]), true
		}
	}
	if !found {
		a, r := e.rng.Float64()*2*math.Pi, x.radius*math.Sqrt(e.rng.Float64())
		to = [3]float64{x.home[0] + r*math.Cos(a), x.home[1], x.home[2] + r*math.Sin(a)}
	}
	if err := e.walkTo(x, to, x.speed); err != nil {
		x.nextWander = e.now + time.Duration(WanderRestMax*float64(time.Second))
	}
}

// noticeNpc fires npc.near and npc.far for visitors coming and going.
func (e *Engine) noticeNpc(x *npc, pos [3]float64) {
	for _, pl := range e.players {
		if !pl.hasPos {
			continue
		}
		d := flat(pl.pos, pos)
		if math.Abs(pl.pos[1]-pos[1]) > politeHeight*2 {
			d = math.Inf(1)
		}
		switch {
		case !x.near[pl.id] && d <= x.def.Notice:
			x.near[pl.id] = true
			e.queue = append(e.queue, event{kind: "npc.near", npc: x.name, who: pl.id})
		case x.near[pl.id] && d > x.def.Notice+NoticeGap:
			delete(x.near, pl.id)
			e.queue = append(e.queue, event{kind: "npc.far", npc: x.name, who: pl.id})
		}
	}
}

// forgetPlayer drops a player who left from the NPCs' near lists.
func (e *Engine) forgetPlayer(id uint32) {
	for _, x := range e.npcOrder {
		delete(x.near, id)
	}
}

// npcPos is where an NPC is now (npc_at, interact range).
func (e *Engine) npcPos(name string) ([3]float64, bool) {
	x := e.npcs[name]
	if x == nil {
		return [3]float64{}, false
	}
	pos, _, _, _ := x.at(e.now)
	return pos, true
}

// NpcBusy reports whether an NPC is walking somewhere (or stopped on the
// way); wsd logic test's wait_arrive waits for it.
func (e *Engine) NpcBusy(name string) (bool, bool) {
	x := e.npcs[name]
	if x == nil {
		return false, false
	}
	return x.busy(), true
}

// ---- actions ----

// npcVerbs are the NPC actions; their main name is an NPC.
var npcVerbs = map[string]verbSpec{
	"npc_go":       {pName, nNpc, map[string]param{"to": {pVec, true}, "speed": {pValue, false}}},
	"npc_follow":   {pName, nNpc, map[string]param{"who": {pValue, false}, "gap": {pValue, false}}},
	"npc_lead":     {pName, nNpc, map[string]param{"to": {pVec, true}, "who": {pValue, false}, "speed": {pValue, false}}},
	"npc_wander":   {pName, nNpc, map[string]param{"radius": {pValue, false}}},
	"npc_stop":     {pName, nNpc, nil},
	"npc_face":     {pName, nNpc, map[string]param{"who": {pValue, false}, "to": {pVec, false}, "yaw": {pValue, false}}},
	"npc_gesture":  {pName, nNpc, map[string]param{"name": {pText, true}}},
	"npc_say":      {pName, nNpc, map[string]param{"text": {pTemplate, true}}},
	"npc_show":     {pName, nNpc, nil},
	"npc_hide":     {pName, nNpc, nil},
	"npc_teleport": {pName, nNpc, map[string]param{"to": {pVec, true}, "yaw": {pValue, false}}},
	"npc_avatar":   {pName, nNpc, map[string]param{"avatar": {pText, true}}},
}

func init() {
	for k, v := range npcVerbs {
		verbs[k] = v
	}
}

// checkNpcAction checks what compile cannot from the parameter kinds.
func (c *compiler) checkNpcAction(label string, a *action, raw Action, ctx ctxInfo) {
	_, hasWho := raw["who"]
	switch a.verb {
	case "npc_follow", "npc_lead":
		if !hasWho && !ctx.player {
			c.ps.addf("%s: %s has no player here; give \"who\"", label, a.verb)
		}
	case "npc_face":
		n := 0
		for _, k := range []string{"who", "to", "yaw"} {
			if _, ok := raw[k]; ok {
				n++
			}
		}
		if n > 1 || (n == 0 && !ctx.player) {
			c.ps.addf("%s: npc_face takes one of who, to or yaw (no player here to face)", label)
		}
	case "npc_gesture":
		if !slices.Contains(contract.NpcGestures, a.text) {
			c.ps.addf("%s.name %q is not a gesture (%s)", label, a.text, strings.Join(contract.NpcGestures, ", "))
		}
	case "npc_avatar":
		if c.p.Public.Npcs[a.name].Model != "" {
			c.ps.addf("%s: %s is a creature (model); only a person's avatar changes", label, a.name)
		}
		checkAvatar(c.ps, label+".avatar", a.text, false)
	}
}

func (s *scope) doNpc(a *action) error {
	e := s.e
	x := e.npcs[a.name]
	vec := func() ([3]float64, error) {
		var p [3]float64
		for k := 0; k < 3; k++ {
			n, err := s.num(a.vec[k], 0)
			if err != nil {
				return p, err
			}
			if math.Abs(n) > 1e5 {
				return p, fmt.Errorf("%s: position %g is out of range", a.verb, n)
			}
			p[k] = n
		}
		return p, nil
	}
	speed := func() (float64, error) {
		v, err := s.num(a.num, x.baseSpeed())
		return math.Max(0.1, math.Min(contract.MaxNpcSpeed, v)), err
	}
	who := func() (*player, error) { return s.target(a.who) }
	switch a.verb {
	case "npc_go", "npc_lead":
		to, err := vec()
		if err != nil {
			return err
		}
		sp, err := speed()
		if err != nil {
			return err
		}
		var pl *player
		if a.verb == "npc_lead" {
			if pl, err = who(); err != nil || pl == nil {
				return err
			}
		}
		e.stopNpc(x)
		x.mode, x.dest = npcGo, to
		if pl != nil {
			x.mode, x.who = npcLead, pl.id
		}
		return e.walkTo(x, to, sp)
	case "npc_follow":
		pl, err := who()
		if err != nil || pl == nil {
			return err
		}
		gap, err := s.num(a.num, DefaultFollowGap)
		if err != nil {
			return err
		}
		e.stopNpc(x)
		x.mode, x.who, x.gap, x.speed = npcFollow, pl.id, math.Max(0.5, math.Min(10, gap)), x.baseSpeed()
		x.seen, x.nextCheck = [3]float64{math.Inf(1)}, 0
		e.follow(x, pl)
	case "npc_wander":
		r, err := s.num(a.num, DefaultWander)
		if err != nil {
			return err
		}
		e.stopNpc(x)
		x.mode, x.radius, x.speed = npcWander, math.Max(0.5, math.Min(MaxWander, r)), x.baseSpeed()
		x.home, x.nextWander = x.st.Pos, e.now
	case "npc_stop":
		e.stopNpc(x)
	case "npc_face":
		yaw := x.st.Yaw
		switch {
		case a.num != nil:
			v, err := s.num(a.num, 0)
			if err != nil {
				return err
			}
			yaw = normYaw(v)
		case a.vec[0] != nil:
			to, err := vec()
			if err != nil {
				return err
			}
			pos, _ := e.npcPos(x.name)
			yaw = heading(pos, to)
		default:
			pl, err := who()
			if err != nil || pl == nil || !pl.hasPos {
				return err
			}
			pos, _ := e.npcPos(x.name)
			yaw = heading(pos, pl.pos)
		}
		if x.busy() {
			x.face = &yaw // turns when it gets there
			return nil
		}
		if math.Abs(normYaw(yaw-x.st.Yaw)) >= FaceSame {
			x.st.Yaw = yaw
			e.d.npcs[x.name] = true
		}
	case "npc_gesture":
		// The same gesture still playing carries on (a crowd walking past
		// a greeter is one wave, not one per visitor).
		if a.text == x.st.Gesture && e.now-time.Duration(x.st.GestureStartMs)*time.Millisecond < GestureHold {
			return nil
		}
		x.st.Gesture, x.st.GestureStartMs = a.text, ms(e.now)
		e.d.npcs[x.name] = true
	case "npc_say":
		text, err := a.tmpl.Render(s)
		if err != nil {
			return err
		}
		if utf8.RuneCountInString(text) > contract.MaxNpcSay {
			return fmt.Errorf("npc_say text is longer than %d characters", contract.MaxNpcSay)
		}
		x.st.Say, x.st.SayStartMs = text, ms(e.now)
		e.d.npcs[x.name] = true
	case "npc_show", "npc_hide":
		if vis := a.verb == "npc_show"; x.st.Visible != vis {
			if !vis {
				e.stopNpc(x)
			}
			x.st.Visible = vis
			e.d.npcs[x.name] = true
		}
	case "npc_teleport":
		to, err := vec()
		if err != nil {
			return err
		}
		e.stopNpc(x)
		x.st.Pos = roundVec(to)
		if a.num != nil {
			v, err := s.num(a.num, 0)
			if err != nil {
				return err
			}
			x.st.Yaw = normYaw(v)
		}
	case "npc_avatar":
		x.st.Avatar = a.text
		e.d.npcs[x.name] = true
	}
	return nil
}

// fnNpcAt is npc_at(name): where the NPC is now, [x, y, z] to the
// centimetre.
func fnNpcAt(env expr.Env, a []expr.Value) (expr.Value, error) {
	name, ok := a[0].Text()
	if !ok {
		return expr.Value{}, fmt.Errorf("npc_at() needs an NPC's name")
	}
	pos, found := env.(*scope).e.npcPos(name)
	if !found {
		return expr.Value{}, fmt.Errorf("npc_at(): no NPC %q", name)
	}
	pos = roundVec(pos)
	return expr.ListValue([]expr.Value{expr.NumValue(pos[0]), expr.NumValue(pos[1]), expr.NumValue(pos[2])}), nil
}
