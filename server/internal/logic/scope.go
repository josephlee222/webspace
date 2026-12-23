package logic

import (
	"errors"
	"fmt"
	"math"
	"sort"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// scope is what an action list runs with: the event, and the current
// player (the event's, or each_player's).
type scope struct {
	e      *Engine
	ev     *event
	player *player
	args   map[string]expr.Value // inside a proc: its arguments
	depth  int                   // procs this scope is inside
}

// Lookup implements expr.Env.
func (s *scope) Lookup(path []string) (expr.Value, error) {
	e := s.e
	root := path[0]
	var v expr.Value
	rest := path[1:]
	switch root {
	case "event":
		v = s.eventField(path[1])
		rest = path[2:]
	case "arg":
		v = expr.NullValue()
		if a, ok := s.args[path[1]]; ok {
			v = a
		}
		rest = path[2:]
	case "player":
		if s.player == nil {
			return expr.Value{}, errors.New("no current player")
		}
		switch path[1] {
		case "id":
			v = expr.NumValue(float64(s.player.id))
		case "name":
			v = expr.TextValue(s.player.name)
		case "key":
			v = expr.TextValue(s.player.keyID)
		default:
			i, ok := e.p.pvarIndex[path[1]]
			if !ok && path[1] == "role" {
				v = expr.TextValue(e.role(s.player)) // a player variable named role shadows it (older spaces)
				break
			}
			if !ok {
				return expr.Value{}, fmt.Errorf("no player variable %q", path[1])
			}
			v = s.player.vars[i]
		}
		rest = path[2:]
	case "state":
		m := e.p.machineIdx[path[1]]
		if m == nil {
			return expr.Value{}, fmt.Errorf("no machine %q", path[1])
		}
		for i, mm := range e.p.machines {
			if mm == m {
				v = expr.TextValue(e.states[i])
			}
		}
		rest = path[2:]
	case "room":
		switch path[1] {
		case "players":
			v = expr.NumValue(float64(len(e.players)))
		case "time":
			v = expr.NumValue(math.Round(e.now.Seconds()*1000) / 1000)
		default:
			return expr.Value{}, fmt.Errorf("no room field %q", path[1])
		}
		rest = path[2:]
	case "data":
		d, ok := e.p.data[path[1]]
		if !ok {
			return expr.Value{}, fmt.Errorf("no data file %q", path[1])
		}
		v = d
		rest = path[2:]
	default:
		i, ok := e.p.varIndex[root]
		if !ok {
			return expr.Value{}, fmt.Errorf("no variable %q", root)
		}
		v = e.vars[i]
	}
	for _, f := range rest {
		m, ok := v.Map()
		if !ok {
			return expr.Value{}, fmt.Errorf("a %s has no field %q", v.Kind(), f)
		}
		if v, ok = m[f]; !ok {
			return expr.Value{}, fmt.Errorf("no field %q", f)
		}
	}
	return v, nil
}

func (s *scope) eventField(f string) expr.Value {
	ev := s.ev
	text := func(x string) expr.Value {
		if x == "" {
			return expr.NullValue()
		}
		return expr.TextValue(x)
	}
	switch f {
	case "name":
		return text(ev.kindName())
	case "who":
		if ev.who == 0 {
			return expr.NullValue()
		}
		return expr.NumValue(float64(ev.who))
	case "value":
		return ev.value
	case "old":
		return ev.old
	case "target":
		return text(ev.target)
	case "zone":
		return text(ev.zone)
	case "pane":
		return text(ev.pane)
	case "button":
		return text(ev.button)
	case "timer":
		return text(ev.timer)
	case "machine":
		return text(ev.machine)
	case "state":
		return text(ev.state)
	case "from":
		return text(ev.from)
	case "var":
		return text(ev.varName)
	case "key":
		return text(ev.key)
	case "npc":
		return text(ev.npc)
	case "canvas":
		return text(ev.canvas)
	case "placed", "erased", "count":
		if ev.kind != "canvas.changed" {
			return expr.NullValue()
		}
		return expr.NumValue(float64(map[string]int{"placed": ev.placed, "erased": ev.erased, "count": ev.count}[f]))
	case "index":
		if ev.item == 0 {
			return expr.NullValue()
		}
		return expr.NumValue(float64(ev.item - 1))
	case "first":
		if ev.kind == "player.join" {
			return expr.BoolValue(ev.first)
		}
	case "away":
		if ev.kind == "player.join" {
			return expr.NumValue(ev.away)
		}
	}
	return expr.NullValue()
}

func (ev *event) kindName() string {
	if ev.kind == "emit" {
		return ev.name
	}
	return ev.kind
}

// ---- functions ----

// allFuncs are the functions rules may call: expr.Builtins plus these.
var allFuncs = func() map[string]*expr.Func {
	m := map[string]*expr.Func{}
	for k, v := range expr.Builtins {
		m[k] = v
	}
	m["random"] = &expr.Func{Min: 1, Max: 2, Fn: fnRandom}
	m["pick"] = &expr.Func{Min: 2, Max: 2, Fn: fnPick}
	m["set_model"] = &expr.Func{Min: 2, Max: 2, Fn: fnSetModel}
	m["shuffle"] = &expr.Func{Min: 1, Max: 1, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		l, ok := a[0].List()
		if !ok {
			return expr.Value{}, errors.New("shuffle() needs a list")
		}
		return pick(env.(*scope).e, l, len(l)), nil
	}}
	m["timer.left"] = &expr.Func{Min: 1, Max: 2, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		e, end, running, err := timerArg(env, a)
		if err != nil {
			return expr.Value{}, err
		}
		if !running || end <= e.now {
			return expr.NumValue(0), nil
		}
		return expr.NumValue(math.Round((end-e.now).Seconds()*1000) / 1000), nil
	}}
	m["timer.running"] = &expr.Func{Min: 1, Max: 2, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		_, _, running, err := timerArg(env, a)
		if err != nil {
			return expr.Value{}, err
		}
		return expr.BoolValue(running), nil
	}}
	addSavedFuncs(m)
	addCanvasFuncs(m)
	addGameFuncs(m)
	m["players_with"] = &expr.Func{Min: 2, Max: 2, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		e := env.(*scope).e
		i, err := pvarArg(e, a[0], "players_with")
		if err != nil {
			return expr.Value{}, err
		}
		n := 0
		for _, pl := range e.players {
			if expr.Equal(pl.vars[i], a[1]) {
				n++
			}
		}
		return expr.NumValue(float64(n)), nil
	}}
	m["ranking"] = &expr.Func{Min: 2, Max: 2, Fn: fnRanking}
	m["npc_at"] = &expr.Func{Min: 1, Max: 1, Fn: fnNpcAt}
	m["player_name"] = &expr.Func{Min: 1, Max: 1, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		id, ok := a[0].Num()
		if !ok {
			return expr.Value{}, errors.New("player_name() needs a player id")
		}
		if pl := env.(*scope).e.byID[uint32(id)]; pl != nil && float64(pl.id) == id {
			return expr.TextValue(pl.name), nil
		}
		return expr.TextValue(""), nil
	}}
	return m
}()

// timerArg finds timer.left/running's timer: (name) or (name, key).
func timerArg(env expr.Env, a []expr.Value) (e *Engine, end time.Duration, running bool, err error) {
	e = env.(*scope).e
	n, ok := a[0].Text()
	if !ok {
		return nil, 0, false, errors.New("name the timer as text, like timer.left('question')")
	}
	i, ok := e.p.timerIndex[n]
	if !ok {
		return nil, 0, false, fmt.Errorf("no timer %q", n)
	}
	if len(a) == 1 {
		return e, e.timers[i].end, e.timers[i].running, nil
	}
	k, err := mapKey(a[1])
	if err != nil {
		return nil, 0, false, err
	}
	end, running = e.keyed[i][k]
	return e, end, running, nil
}

func pvarArg(e *Engine, v expr.Value, fn string) (int, error) {
	n, ok := v.Text()
	if !ok {
		return 0, fmt.Errorf("%s() needs a player variable name as text", fn)
	}
	i, ok := e.p.pvarIndex[n]
	if !ok {
		return 0, fmt.Errorf("%s(): no player variable %q", fn, n)
	}
	return i, nil
}

func fnRandom(env expr.Env, a []expr.Value) (expr.Value, error) {
	e := env.(*scope).e
	lo, hi := 0.0, 0.0
	x, ok := a[0].Num()
	if !ok {
		return expr.Value{}, errors.New("random() needs numbers")
	}
	if len(a) == 1 { // random(n): 0 .. n-1
		hi = x - 1
	} else {
		y, ok := a[1].Num()
		if !ok {
			return expr.Value{}, errors.New("random() needs numbers")
		}
		lo, hi = x, y
	}
	lo, hi = math.Ceil(lo), math.Floor(hi)
	if hi < lo || hi-lo > 1e9 {
		return expr.Value{}, errors.New("random() range is empty or too large")
	}
	return expr.NumValue(lo + float64(e.rng.IntN(int(hi-lo)+1))), nil
}

func fnPick(env expr.Env, a []expr.Value) (expr.Value, error) {
	l, ok := a[0].List()
	if !ok {
		return expr.Value{}, errors.New("pick() needs a list")
	}
	n, ok := a[1].Num()
	if !ok || n < 0 || n != math.Trunc(n) {
		return expr.Value{}, errors.New("pick() needs a whole number of items")
	}
	if int(n) > len(l) {
		n = float64(len(l))
	}
	if n > contract.MaxListItems {
		return expr.Value{}, fmt.Errorf("pick() of more than %d items", contract.MaxListItems)
	}
	return pick(env.(*scope).e, l, int(n)), nil
}

// pick returns n distinct items of l in random order (partial Fisher-Yates).
func pick(e *Engine, l []expr.Value, n int) expr.Value {
	idx := make([]int, len(l))
	for i := range idx {
		idx[i] = i
	}
	out := make([]expr.Value, n)
	for i := 0; i < n; i++ {
		j := i + e.rng.IntN(len(idx)-i)
		idx[i], idx[j] = idx[j], idx[i]
		out[i] = l[idx[i]]
	}
	return expr.ListValue(out)
}

// fnRanking is ranking('score', 5): the top players by a player variable,
// as a list of {id, name, value, place}; ties share a place.
func fnRanking(env expr.Env, a []expr.Value) (expr.Value, error) {
	e := env.(*scope).e
	i, err := pvarArg(e, a[0], "ranking")
	if err != nil {
		return expr.Value{}, err
	}
	n, ok := a[1].Num()
	if !ok || n < 0 {
		return expr.Value{}, errors.New("ranking() needs how many players to list")
	}
	pls := append([]*player(nil), e.players...)
	for _, pl := range pls {
		if _, ok := pl.vars[i].Num(); !ok {
			return expr.Value{}, fmt.Errorf("ranking(): %q is not a number", e.p.pvars[i].name)
		}
	}
	sort.SliceStable(pls, func(x, y int) bool {
		a, _ := pls[x].vars[i].Num()
		b, _ := pls[y].vars[i].Num()
		return a > b
	})
	if int(n) < len(pls) {
		pls = pls[:int(n)]
	}
	out := make([]expr.Value, len(pls))
	place := 0
	for k, pl := range pls {
		v, _ := pl.vars[i].Num()
		if k == 0 {
			place = 1
		} else if prev, _ := pls[k-1].vars[i].Num(); v != prev {
			place = k + 1
		}
		out[k] = expr.MapValue(map[string]expr.Value{
			"id": expr.NumValue(float64(pl.id)), "name": expr.TextValue(pl.name),
			"value": pl.vars[i], "place": expr.NumValue(float64(place)),
		})
	}
	return expr.ListValue(out), nil
}

// ---- actions ----

// run runs actions in order. It returns false when it stopped early: an
// action failed (the rest of this rule is skipped) or logic paused.
func (s *scope) run(list []*action) bool {
	for _, a := range list {
		if s.e.paused != "" {
			return false
		}
		s.e.budget--
		if s.e.budget < 0 {
			s.e.pause(fmt.Sprintf("more than %d actions in one tick (at %s)", s.e.allowance(), a.loc))
			return false
		}
		if err := s.do(a); err != nil {
			if !errors.Is(err, errStop) {
				s.e.errorf("%s: %v", a.loc, err)
			}
			return false
		}
	}
	return true
}

// timerKey evaluates a timer action's key ("" without one).
func (s *scope) timerKey(a *action) (string, error) {
	if a.key == nil {
		return "", nil
	}
	k, err := s.keyOf(a.key)
	if err == nil && (k == "" || len(k) > 64) {
		err = errors.New("a timer key must be 1 to 64 characters")
	}
	return k, err
}

// errStop ends an action list without reporting anything more.
var errStop = errors.New("stop")

func (s *scope) eval(x *expr.Expr) (expr.Value, error) {
	if x == nil {
		return expr.NullValue(), nil
	}
	return x.Eval(s)
}

func (s *scope) num(x *expr.Expr, def float64) (float64, error) {
	if x == nil {
		return def, nil
	}
	v, err := x.Eval(s)
	if err != nil {
		return 0, err
	}
	n, ok := v.Num()
	if !ok {
		return 0, fmt.Errorf("%q gave a %s, need a number", x.Source(), v.Kind())
	}
	return n, nil
}

// target finds the player a "who" or "to" names. nil x means the current
// player (who) or everyone (to: ok false, nil player).
func (s *scope) target(x *expr.Expr) (*player, error) {
	if x == nil {
		return s.player, nil
	}
	v, err := x.Eval(s)
	if err != nil {
		return nil, err
	}
	id, ok := v.Num()
	if !ok {
		return nil, fmt.Errorf("%q gave a %s, need a player id", x.Source(), v.Kind())
	}
	return s.e.byID[uint32(id)], nil // nil: that player has left; skip quietly
}

func (s *scope) do(a *action) error {
	e := s.e
	switch a.verb {
	case "set", "add", "push", "put", "remove", "set_at":
		i := e.p.varIndex[a.name]
		cur := e.vars[i]
		nv, err := s.newValue(a, cur)
		if err != nil {
			return err
		}
		return s.setVar(i, nv)
	case "set_player", "add_player", "push_player", "put_player", "remove_player", "set_at_player":
		pl := s.player
		if a.who != nil {
			var err error
			if pl, err = s.target(a.who); err != nil {
				return err
			}
		}
		if pl == nil {
			return nil
		}
		i := e.p.pvarIndex[a.name]
		nv, err := s.newValue(a, pl.vars[i])
		if err != nil {
			return err
		}
		return s.setPlayerVar(pl, i, nv)
	case "reset":
		return s.reset(a)
	case "split_players":
		return s.splitPlayers(a)
	case "goto":
		return s.gotoState(a.machine, a.name)
	case "start_timer":
		secs, err := s.num(a.secs, 0)
		if err != nil {
			return err
		}
		secs = math.Max(MinTimerSeconds, math.Min(MaxTimerSeconds, secs))
		i := e.p.timerIndex[a.name]
		key, err := s.timerKey(a)
		if err != nil {
			return err
		}
		end := e.now + time.Duration(secs*float64(time.Second))
		if e.p.timerSaved[i] && e.opts.Saved != nil {
			if err := e.opts.Saved.SetTimer(a.name, key, e.wallMs(end)); err != nil {
				return err
			}
		}
		if !e.setTimerEnd(i, key, end) {
			return fmt.Errorf("start_timer: more than %d keyed timers running", MaxKeyedTimers)
		}
	case "stop_timer":
		i := e.p.timerIndex[a.name]
		key, err := s.timerKey(a)
		if err != nil {
			return err
		}
		if e.stopTimer(i, key) && e.p.timerSaved[i] && e.opts.Saved != nil {
			return e.opts.Saved.SetTimer(a.name, key, 0)
		}
	case "show", "hide":
		t := e.things[a.name]
		if vis := a.verb == "show"; t.Visible != vis {
			t.Visible = vis
			e.d.things[a.name] = true
		}
	case "move":
		var p [3]float64
		for k := 0; k < 3; k++ {
			n, err := s.num(a.vec[k], 0)
			if err != nil {
				return err
			}
			if math.Abs(n) > 1e5 {
				return fmt.Errorf("move: position %g is out of range", n)
			}
			p[k] = n
		}
		secs, err := s.num(a.secs, 0.5)
		if err != nil {
			return err
		}
		t := e.things[a.name]
		t.Pos = &p
		t.MoveSeconds = math.Max(0, math.Min(60, secs))
		t.MoveStartMs = ms(e.now)
		e.d.things[a.name] = true
	case "animate":
		t := e.things[a.name]
		t.Anim, t.Loop, t.AnimStartMs = a.text, a.loop, ms(e.now)
		e.d.things[a.name] = true
	case "light":
		l := e.lights[a.name]
		if a.val != nil {
			v, err := a.val.Eval(s)
			if err != nil {
				return err
			}
			on, ok := v.Bool()
			if !ok {
				return fmt.Errorf("light on: %q gave a %s, need true or false", a.val.Source(), v.Kind())
			}
			l.On = on
		}
		if a.text != "" {
			l.Color = a.text
		}
		if a.energy != nil {
			n, err := s.num(a.energy, 0)
			if err != nil {
				return err
			}
			n = math.Max(0, math.Min(100, n))
			l.Energy = &n
		}
		e.d.lights[a.name] = true
	case "portal_state":
		v, err := a.val.Eval(s)
		if err != nil {
			return err
		}
		on, ok := v.Bool()
		if !ok {
			return fmt.Errorf("portal_state active: %q gave a %s, need true or false", a.val.Source(), v.Kind())
		}
		if pt := e.portals[a.name]; pt.Active != on {
			pt.Active = on
			e.d.portals[a.name] = true
		}
	case "show_pane", "hide_pane", "set_pane":
		return s.pane(a)
	case "set_item":
		return s.doSetItem(a)
	case "canvas_clear", "canvas_copy", "canvas_allow", "canvas_ghost", "canvas_label", "canvas_owner",
		"canvas_store", "canvas_load", "canvas_drop":
		return s.doCanvas(a)
	case "npc_go", "npc_follow", "npc_lead", "npc_wander", "npc_stop", "npc_face", "npc_gesture", "npc_say",
		"npc_show", "npc_hide", "npc_teleport", "npc_avatar":
		return s.doNpc(a)
	case "toast", "chat":
		text, err := a.tmpl.Render(s)
		if err != nil {
			return err
		}
		if len(text) > contract.MaxTextBytes {
			return fmt.Errorf("%s text is longer than %d bytes", a.verb, contract.MaxTextBytes)
		}
		var to uint32
		if a.verb == "toast" && a.who != nil {
			pl, err := s.target(a.who)
			if err != nil || pl == nil {
				return err
			}
			to = pl.id
		}
		if to != 0 {
			if pl := e.byID[to]; pl != nil && !pl.notices.take(e.now, ownNoticeRate, ownNoticeBurst) {
				return fmt.Errorf("toast to %s dropped: more than %g a second to one player", pl.name, ownNoticeRate)
			}
		} else if !e.notices.take(e.now, noticeRate, noticeBurst) {
			return fmt.Errorf("%s dropped: more than %g a second", a.verb, noticeRate)
		}
		e.effects = append(e.effects, Effect{Kind: a.verb, To: to, Text: text})
	case "sound":
		var to uint32
		if a.who != nil {
			pl, err := s.target(a.who)
			if err != nil || pl == nil {
				return err
			}
			to = pl.id
		}
		e.effects = append(e.effects, Effect{Kind: "sound", To: to, Name: a.name})
	case "teleport":
		pl, err := s.target(a.who)
		if err != nil || pl == nil {
			return err
		}
		spawn, err := a.tmpl.Render(s)
		if err != nil {
			return err
		}
		if spawn == "" || len(spawn) > contract.MaxNodeNameLen {
			return fmt.Errorf("teleport: %q is not a spawn point's name", spawn)
		}
		e.effects = append(e.effects, Effect{Kind: "teleport", To: pl.id, Name: spawn})
	case "portal":
		pl, err := s.target(a.who)
		if err != nil {
			return err
		}
		var to uint32
		if pl != nil {
			to = pl.id
		} else if a.who != nil {
			return nil
		}
		title := ""
		if a.tmpl != nil {
			if title, err = a.tmpl.Render(s); err != nil {
				return err
			}
		}
		e.effects = append(e.effects, Effect{Kind: "portal", To: to, URL: a.text, Text: title})
	case "emit":
		v, err := s.eval(a.val)
		if err != nil {
			return err
		}
		e.queue = append(e.queue, event{kind: "emit", name: a.name, value: v, who: s.whoID(), depth: s.ev.depth + 1})
	case "call":
		pr := e.p.procs[a.name]
		if pr == nil || s.depth >= MaxCallDepth {
			return fmt.Errorf("call %s: no such proc, or more than %d deep", a.name, MaxCallDepth)
		}
		args := make(map[string]expr.Value, len(a.data))
		for _, kv := range a.data {
			v, err := s.eval(kv.val)
			if err != nil {
				return err
			}
			args[kv.key] = v
		}
		inner := &scope{e: e, ev: s.ev, player: s.player, args: args, depth: s.depth + 1}
		if !inner.run(pr.do) {
			return errStop
		}
	case "each_player":
		for _, pl := range append([]*player(nil), e.players...) {
			if e.byID[pl.id] != pl {
				continue // left meanwhile
			}
			inner := &scope{e: e, ev: s.ev, player: pl, args: s.args, depth: s.depth}
			if a.cond != nil {
				ok, err := a.cond.EvalBool(inner)
				if err != nil {
					return err
				}
				if !ok {
					continue
				}
			}
			if !inner.run(a.kids) {
				return errStop
			}
		}
	case "if":
		ok, err := a.cond.EvalBool(s)
		if err != nil {
			return err
		}
		list := a.elses
		if ok {
			list = a.kids
		}
		if !s.run(list) {
			return errStop
		}
	default:
		return fmt.Errorf("unknown action %q", a.verb)
	}
	return nil
}

func (s *scope) whoID() uint32 {
	if s.player != nil {
		return s.player.id
	}
	return 0
}

// newValue works out an action's new value for a variable from its current
// one. Values are shared (with other rooms, kept players, the saved store),
// so lists and maps are copied, never changed in place.
func (s *scope) newValue(a *action, cur expr.Value) (expr.Value, error) {
	verb := strings.TrimSuffix(a.verb, "_player")
	switch verb {
	case "set":
		return s.eval(a.val)
	case "add":
		by := 1.0
		if a.val != nil {
			var err error
			if by, err = s.num(a.val, 1); err != nil {
				return expr.Value{}, err
			}
		}
		if a.key != nil {
			m, ok := cur.Map()
			if !ok {
				return expr.Value{}, fmt.Errorf("add with key: %q is a %s, not a map", a.name, cur.Kind())
			}
			k, err := s.keyOf(a.key)
			if err != nil {
				return expr.Value{}, err
			}
			old := expr.NumValue(0)
			if x, ok := m[k]; ok {
				old = x
			}
			n, err := addNum(a.name+"."+k, old, by)
			if err != nil {
				return expr.Value{}, err
			}
			return putKey(m, k, n), nil
		}
		return addNum(a.name, cur, by)
	case "push":
		l, ok := cur.List()
		if !ok {
			return expr.Value{}, fmt.Errorf("push: %q is a %s, not a list", a.name, cur.Kind())
		}
		v, err := s.eval(a.val)
		if err != nil {
			return expr.Value{}, err
		}
		out := make([]expr.Value, len(l), len(l)+1)
		copy(out, l)
		return expr.ListValue(append(out, v)), nil
	case "put":
		m, ok := cur.Map()
		if !ok {
			return expr.Value{}, fmt.Errorf("put: %q is a %s, not a map", a.name, cur.Kind())
		}
		k, err := s.keyOf(a.key)
		if err != nil {
			return expr.Value{}, err
		}
		v, err := s.eval(a.val)
		if err != nil {
			return expr.Value{}, err
		}
		return putKey(m, k, v), nil
	case "remove":
		kv, err := s.eval(a.key)
		if err != nil {
			return expr.Value{}, err
		}
		return removeAt(a.name, cur, kv)
	case "set_at":
		path := make([]expr.Value, len(a.at))
		for i, x := range a.at {
			v, err := s.eval(x)
			if err != nil {
				return expr.Value{}, err
			}
			path[i] = v
		}
		v, err := s.eval(a.val)
		if err != nil {
			return expr.Value{}, err
		}
		return setIn(a.name, cur, path, v)
	}
	return expr.Value{}, fmt.Errorf("unknown action %q", a.verb)
}

func addNum(name string, cur expr.Value, by float64) (expr.Value, error) {
	n, ok := cur.Num()
	if !ok {
		return expr.Value{}, fmt.Errorf("add: %q is a %s, not a number", name, cur.Kind())
	}
	r := n + by
	if math.IsInf(r, 0) || math.IsNaN(r) {
		return expr.Value{}, errors.New("add: number out of range")
	}
	return expr.NumValue(r), nil
}

// keyOf evaluates a map key: text, or a number written as text.
func (s *scope) keyOf(x *expr.Expr) (string, error) {
	v, err := s.eval(x)
	if err != nil {
		return "", err
	}
	return mapKey(v)
}

func mapKey(v expr.Value) (string, error) {
	if t, ok := v.Text(); ok {
		return t, nil
	}
	if n, ok := v.Num(); ok {
		return expr.FormatNum(n), nil
	}
	return "", fmt.Errorf("a map key must be text or a number, not a %s", v.Kind())
}

func putKey(m map[string]expr.Value, k string, v expr.Value) expr.Value {
	out := make(map[string]expr.Value, len(m)+1)
	for x, y := range m {
		out[x] = y
	}
	out[k] = v
	return expr.MapValue(out)
}

// listIndex turns v into an index of a list of n items.
func listIndex(v expr.Value, n int) (int, error) {
	f, ok := v.Num()
	if !ok || f != math.Trunc(f) {
		return 0, fmt.Errorf("a list index must be a whole number, not %s", v.String())
	}
	if f < 0 || int(f) >= n {
		return 0, fmt.Errorf("index %s is outside the list (%d items)", expr.FormatNum(f), n)
	}
	return int(f), nil
}

// removeAt removes a map's key (missing keys are fine) or a list's item.
func removeAt(name string, cur, key expr.Value) (expr.Value, error) {
	if m, ok := cur.Map(); ok {
		k, err := mapKey(key)
		if err != nil {
			return expr.Value{}, err
		}
		if _, has := m[k]; !has {
			return cur, nil
		}
		out := make(map[string]expr.Value, len(m))
		for x, y := range m {
			if x != k {
				out[x] = y
			}
		}
		return expr.MapValue(out), nil
	}
	if l, ok := cur.List(); ok {
		i, err := listIndex(key, len(l))
		if err != nil {
			return expr.Value{}, err
		}
		out := make([]expr.Value, 0, len(l)-1)
		out = append(append(out, l[:i]...), l[i+1:]...)
		return expr.ListValue(out), nil
	}
	return expr.Value{}, fmt.Errorf("remove: %q is a %s, not a map or list", name, cur.Kind())
}

// setIn returns cur with the item at path set to v: map keys may be new at
// the last step only; list indexes must exist.
func setIn(name string, cur expr.Value, path []expr.Value, v expr.Value) (expr.Value, error) {
	if len(path) == 0 {
		return v, nil
	}
	if m, ok := cur.Map(); ok {
		k, err := mapKey(path[0])
		if err != nil {
			return expr.Value{}, err
		}
		inner, has := m[k]
		if !has && len(path) > 1 {
			return expr.Value{}, fmt.Errorf("set_at: %q has no %q", name, k)
		}
		nv, err := setIn(name+"."+k, inner, path[1:], v)
		if err != nil {
			return expr.Value{}, err
		}
		return putKey(m, k, nv), nil
	}
	if l, ok := cur.List(); ok {
		i, err := listIndex(path[0], len(l))
		if err != nil {
			return expr.Value{}, err
		}
		nv, err := setIn(fmt.Sprintf("%s[%d]", name, i), l[i], path[1:], v)
		if err != nil {
			return expr.Value{}, err
		}
		out := make([]expr.Value, len(l))
		copy(out, l)
		out[i] = nv
		return expr.ListValue(out), nil
	}
	return expr.Value{}, fmt.Errorf("set_at: %q is a %s, not a map or list", name, cur.Kind())
}

// checkValue enforces the value limits and keeps a variable's kind.
func checkValue(name string, old, v expr.Value) error {
	if v.Kind() != old.Kind() {
		return fmt.Errorf("%q holds a %s; it cannot become a %s", name, old.Kind(), v.Kind())
	}
	return checkSize(v)
}

func checkSize(v expr.Value) error { return checkSizeAt(v, 0) }

func checkSizeAt(v expr.Value, depth int) error {
	if t, ok := v.Text(); ok && len(t) > contract.MaxTextBytes {
		return fmt.Errorf("text is longer than %d bytes", contract.MaxTextBytes)
	}
	l, isList := v.List()
	m, isMap := v.Map()
	if !isList && !isMap {
		return nil
	}
	if depth >= MaxValueDepth {
		return fmt.Errorf("lists and maps nest more than %d deep", MaxValueDepth)
	}
	if len(l) > contract.MaxListItems || len(m) > contract.MaxListItems {
		return fmt.Errorf("%s has more than %d items", v.Kind(), contract.MaxListItems)
	}
	for _, it := range l {
		if err := checkSizeAt(it, depth+1); err != nil {
			return err
		}
	}
	for k, it := range m {
		if len(k) > contract.MaxTextBytes {
			return fmt.Errorf("map key is longer than %d bytes", contract.MaxTextBytes)
		}
		if err := checkSizeAt(it, depth+1); err != nil {
			return err
		}
	}
	return nil
}

func (s *scope) setVar(i int, v expr.Value) error {
	e := s.e
	def := e.p.vars[i]
	old := e.vars[i]
	if err := checkValue(def.name, old, v); err != nil {
		return err
	}
	if expr.Equal(old, v) {
		return nil
	}
	if !s.budgetBytes(v.Size() - old.Size()) {
		return errStop
	}
	if def.saved && e.opts.Saved != nil {
		if err := e.opts.Saved.SetRoom(def.name, v); err != nil {
			e.varBytes -= v.Size() - old.Size()
			return err
		}
	}
	e.vars[i] = v
	if !def.private {
		e.d.vars[i] = true
	}
	e.queue = append(e.queue, event{kind: "var.changed", varName: def.name, value: v, old: old, depth: s.ev.depth + 1})
	return nil
}

func (s *scope) setPlayerVar(pl *player, i int, v expr.Value) error {
	e := s.e
	def := e.p.pvars[i]
	old := pl.vars[i]
	if err := checkValue(def.name, old, v); err != nil {
		return err
	}
	if expr.Equal(old, v) {
		return nil
	}
	if !s.budgetBytes(v.Size() - old.Size()) {
		return errStop
	}
	if def.saved && e.opts.Saved != nil && pl.key != "" {
		if err := e.opts.Saved.SetPlayer(pl.key, def.name, v); err != nil {
			e.varBytes -= v.Size() - old.Size()
			return err
		}
	}
	pl.vars[i] = v
	if !def.private {
		e.d.player(pl.id, i)
	}
	e.queue = append(e.queue, event{kind: "var.changed", varName: def.name, value: v, old: old, who: pl.id,
		depth: s.ev.depth + 1})
	return nil
}

func (s *scope) budgetBytes(delta int) bool {
	e := s.e
	e.varBytes += delta
	if e.varBytes > MaxVarBytes {
		e.varBytes -= delta
		e.pause(fmt.Sprintf("variables would use more than %d bytes", MaxVarBytes))
		return false
	}
	return true
}

func (s *scope) gotoState(m *machine, state string) error {
	e := s.e
	mi := 0
	for i, mm := range e.p.machines {
		if mm == m {
			mi = i
		}
	}
	old := e.states[mi]
	if !s.run(m.states[old].exit) {
		return errStop
	}
	e.states[mi] = state
	e.d.states[mi] = true
	if !s.run(m.states[state].enter) {
		return errStop
	}
	d := s.ev.depth + 1
	e.queue = append(e.queue,
		event{kind: "state.exit", machine: m.name, state: old, depth: d},
		event{kind: "state.enter", machine: m.name, state: state, from: old, depth: d})
	return nil
}

// maxPaneBytes caps one pane's data.
const maxPaneBytes = 8 << 10

func (s *scope) pane(a *action) error {
	e := s.e
	var ps *PaneState
	var pl *player
	if a.who != nil {
		var err error
		if pl, err = s.target(a.who); err != nil || pl == nil {
			return err
		}
		ps = pl.personal[a.name]
		if ps == nil {
			if a.verb == "hide_pane" {
				return nil
			}
			ps = &PaneState{}
			pl.personal[a.name] = ps
		}
	} else {
		ps = e.panes[a.name]
	}
	if len(a.data) > 0 {
		next := map[string]expr.Value{}
		for k, v := range ps.Data {
			next[k] = v
		}
		for _, kv := range a.data {
			v, err := s.eval(kv.val)
			if err != nil {
				return fmt.Errorf("data.%s: %w", kv.key, err)
			}
			if err := checkSize(v); err != nil {
				return fmt.Errorf("data.%s: %w", kv.key, err)
			}
			next[kv.key] = v
		}
		size := 0
		for k, v := range next {
			size += len(k) + v.Size()
		}
		if size > maxPaneBytes {
			return fmt.Errorf("pane data would be %d bytes, more than %d", size, maxPaneBytes)
		}
		ps.Data = next
	}
	switch a.verb {
	case "show_pane":
		ps.Visible = true
	case "hide_pane":
		ps.Visible = false
	}
	if pl != nil {
		if !ps.Visible && a.verb == "hide_pane" {
			delete(pl.personal, a.name)
		}
		e.d.pane(pl.id, a.name)
	} else {
		e.d.panes[a.name] = true
	}
	return nil
}
