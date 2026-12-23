package logic

import (
	"encoding/json"
	"fmt"
	"net/url"
	"sort"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// Parameter kinds.
type pkind uint8

const (
	pName     pkind = iota // a name of something (see verbSpec.main)
	pValue                 // a JSON string is an expression; anything else a literal value
	pTemplate              // text with {{expression}} parts
	pText                  // plain text
	pBool                  // true or false
	pVec                   // [x, y, z], each a value
	pActions               // a list of actions
	pData                  // {"key": value, ...}
	pCond                  // an expression that must give true or false
	pPath                  // [key or index, ...] into lists and maps, each a value
	pCanvas                // a canvas name: text with {{expression}} parts
	pNames                 // a list of names
)

// What a verb's main name refers to.
type nkind uint8

const (
	nNone nkind = iota
	nVar
	nPlayerVar
	nState
	nTimer
	nThing
	nLight
	nPortal
	nSound
	nPane
	nReset // variables, player variables and sets
	nEmit
	nNpc
	nSet
	nProc
	nCanvas
)

type param struct {
	kind     pkind
	required bool
}

type verbSpec struct {
	main   pkind // kind of the verb key's own value
	name   nkind // for main == pName
	params map[string]param
}

var verbs = map[string]verbSpec{
	"set":           {pName, nVar, map[string]param{"to": {pValue, true}}},
	"add":           {pName, nVar, map[string]param{"by": {pValue, false}, "key": {pValue, false}}},
	"push":          {pName, nVar, map[string]param{"value": {pValue, true}}},
	"put":           {pName, nVar, map[string]param{"key": {pValue, true}, "value": {pValue, true}}},
	"remove":        {pName, nVar, map[string]param{"key": {pValue, true}}},
	"set_at":        {pName, nVar, map[string]param{"at": {pPath, true}, "to": {pValue, true}}},
	"set_player":    {pName, nPlayerVar, map[string]param{"to": {pValue, true}, "who": {pValue, false}}},
	"add_player":    {pName, nPlayerVar, map[string]param{"by": {pValue, false}, "key": {pValue, false}, "who": {pValue, false}}},
	"push_player":   {pName, nPlayerVar, map[string]param{"value": {pValue, true}, "who": {pValue, false}}},
	"put_player":    {pName, nPlayerVar, map[string]param{"key": {pValue, true}, "value": {pValue, true}, "who": {pValue, false}}},
	"remove_player": {pName, nPlayerVar, map[string]param{"key": {pValue, true}, "who": {pValue, false}}},
	"set_at_player": {pName, nPlayerVar, map[string]param{"at": {pPath, true}, "to": {pValue, true}, "who": {pValue, false}}},
	"split_players": {pName, nPlayerVar, map[string]param{"into": {pValue, true}, "who": {pValue, false}}},
	"reset":         {pNames, nReset, map[string]param{"who": {pValue, false}}},
	"goto":          {pName, nState, map[string]param{"machine": {pText, false}}},
	"start_timer":   {pName, nTimer, map[string]param{"seconds": {pValue, true}, "key": {pValue, false}}},
	"stop_timer":    {pName, nTimer, map[string]param{"key": {pValue, false}}},
	"show":          {pName, nThing, nil},
	"hide":          {pName, nThing, nil},
	"move":          {pName, nThing, map[string]param{"to": {pVec, true}, "seconds": {pValue, false}}},
	"animate":       {pName, nThing, map[string]param{"name": {pText, true}, "loop": {pBool, false}}},
	"light":         {pName, nLight, map[string]param{"on": {pValue, false}, "color": {pText, false}, "energy": {pValue, false}}},
	"portal_state":  {pName, nPortal, map[string]param{"active": {pValue, true}}},
	"set_item": {pName, nSet, map[string]param{"index": {pValue, true}, "model": {pValue, false},
		"label": {pTemplate, false}}},
	// Build canvases; the canvas may be a template, such as "bench{{arg.n}}".
	"canvas_clear": {pCanvas, nCanvas, nil},
	"canvas_copy":  {pCanvas, nCanvas, map[string]param{"from": {pTemplate, true}}},
	"canvas_allow": {pCanvas, nCanvas, map[string]param{"who": {pValue, true}}},
	"canvas_ghost": {pCanvas, nCanvas, map[string]param{"blueprint": {pValue, true}}},
	"canvas_label": {pCanvas, nCanvas, map[string]param{"text": {pTemplate, true}}},
	"canvas_owner": {pCanvas, nCanvas, map[string]param{"who": {pValue, false}}},
	"canvas_store": {pCanvas, nCanvas, map[string]param{"slot": {pValue, true}, "player": {pBool, false}}},
	"canvas_load":  {pCanvas, nCanvas, map[string]param{"slot": {pValue, true}}},
	"canvas_drop":  {pValue, nNone, nil},
	"sound":        {pName, nSound, map[string]param{"to": {pValue, false}}},
	"show_pane":    {pName, nPane, map[string]param{"to": {pValue, false}, "data": {pData, false}}},
	"hide_pane":    {pName, nPane, map[string]param{"to": {pValue, false}}},
	"set_pane":     {pName, nPane, map[string]param{"to": {pValue, false}, "data": {pData, true}}},
	"toast":        {pTemplate, nNone, map[string]param{"to": {pValue, false}}},
	"chat":         {pTemplate, nNone, nil},
	"teleport":     {pTemplate, nNone, map[string]param{"who": {pValue, false}}},
	"portal":       {pText, nNone, map[string]param{"title": {pTemplate, false}, "who": {pValue, false}}},
	"emit":         {pName, nEmit, map[string]param{"value": {pValue, false}}},
	"call":         {pName, nProc, map[string]param{"args": {pData, false}}},
	"each_player":  {pActions, nNone, map[string]param{"if": {pCond, false}}},
	"if":           {pCond, nNone, map[string]param{"then": {pActions, true}, "else": {pActions, false}}},
}

// action is one compiled action.
type action struct {
	verb    string
	loc     string
	name    string   // the verb's main name
	names   []string // reset: what it sets back
	machine *machine // goto
	val     *expr.Expr
	key     *expr.Expr   // put, remove, add, timers: a map key
	at      []*expr.Expr // set_at: the path
	who     *expr.Expr   // who / to: a player id, or nil for everyone
	secs    *expr.Expr
	energy  *expr.Expr
	vec     [3]*expr.Expr
	tmpl    *expr.Template
	text    string // color, animation name, portal url
	loop    bool
	player  bool           // canvas_store: file the slot under the current player
	canvas  *expr.Template // canvas actions: the canvas
	data    []dataKV
	num     *expr.Expr // an NPC action's speed, gap, radius or yaw
	cond    *expr.Expr
	kids    []*action
	elses   []*action
}

type dataKV struct {
	key string
	val *expr.Expr
}

func (c *compiler) actions(label string, list []Action, ctx ctxInfo) []*action {
	out := make([]*action, 0, len(list))
	for i, a := range list {
		if x := c.action(fmt.Sprintf("%s[%d]", label, i), a, ctx); x != nil {
			out = append(out, x)
		}
	}
	return out
}

func (c *compiler) action(label string, a Action, ctx ctxInfo) *action {
	c.count++
	var found []string
	for _, k := range sortedKeys(a) {
		if _, ok := verbs[k]; ok {
			found = append(found, k)
		}
	}
	// "if" is both an action and a parameter of each_player.
	if len(found) == 2 && found[1] == "if" {
		if _, takesIf := verbs[found[0]].params["if"]; takesIf {
			found = found[:1]
		}
	}
	if len(found) > 1 {
		c.ps.addf("%s: has two actions, %q and %q; use one object per action", label, found[0], found[1])
		return nil
	}
	verb := ""
	if len(found) == 1 {
		verb = found[0]
	}
	if verb == "" {
		c.ps.addf("%s: no action (one of %s)", label, strings.Join(sortedKeys(verbs), ", "))
		return nil
	}
	spec := verbs[verb]
	out := &action{verb: verb, loc: label}
	keys := make([]string, 0, len(a))
	for k := range a {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		if k == verb {
			continue
		}
		if _, ok := spec.params[k]; !ok {
			c.ps.addf("%s: %s does not take %q", label, verb, k)
		}
	}
	for _, k := range sortedKeys(spec.params) {
		if _, ok := a[k]; !ok && spec.params[k].required {
			c.ps.addf("%s: %s needs %q", label, verb, k)
		}
	}

	// The verb's own value.
	raw := a[verb]
	inner := ctx
	switch spec.main {
	case pName:
		out.name = c.str(label+"."+verb, raw)
	case pTemplate:
		out.tmpl = c.templ(label+"."+verb, raw, ctx)
	case pText:
		out.text = c.str(label+"."+verb, raw)
	case pNames:
		var err error
		if out.names, err = nameList(raw); err != nil {
			c.ps.addf("%s.%s %v", label, verb, err)
		}
	case pActions:
		inner.player = true
	case pCond:
		out.cond = c.cond(label+"."+verb, raw, ctx)
	case pCanvas:
		out.canvas = c.templ(label+"."+verb, raw, ctx)
		c.checkCanvas(label+"."+verb, out.canvas, true)
	case pValue:
		out.val = c.value(label+"."+verb, raw, ctx)
	}

	// Parameters.
	for _, k := range sortedKeys(spec.params) {
		raw, ok := a[k]
		if !ok {
			continue
		}
		pl := label + "." + k
		switch k {
		case "to":
			if verb == "move" || strings.HasPrefix(verb, "npc_") {
				out.vec = c.vec(pl, raw, ctx)
			} else if verb == "set" || verb == "set_player" || verb == "set_at" || verb == "set_at_player" {
				out.val = c.value(pl, raw, ctx)
			} else {
				out.who = c.value(pl, raw, ctx)
			}
		case "who":
			out.who = c.value(pl, raw, ctx)
		case "key", "index", "slot":
			out.key = c.value(pl, raw, ctx)
		case "blueprint":
			out.val = c.value(pl, raw, ctx)
			c.checkBlueprint(pl, out.val, out.canvas)
		case "from":
			out.tmpl = c.templ(pl, raw, ctx)
			c.checkCanvas(pl, out.tmpl, false)
		case "player":
			if err := json.Unmarshal(raw, &out.player); err != nil {
				c.ps.addf("%s must be true or false", pl)
			}
			if out.player && !ctx.player {
				c.ps.addf("%s: there is no current player here (use each_player, or a player event)", pl)
			}
		case "model":
			out.val = c.value(pl, raw, ctx)
		case "label":
			out.tmpl = c.templ(pl, raw, ctx)
		case "at":
			out.at = c.path(pl, raw, ctx)
		case "by", "value", "on", "active", "into":
			out.val = c.value(pl, raw, ctx)
		case "seconds":
			out.secs = c.value(pl, raw, ctx)
		case "speed", "gap", "radius", "yaw":
			out.num = c.value(pl, raw, ctx)
		case "text":
			out.tmpl = c.templ(pl, raw, ctx)
		case "avatar":
			out.text = c.str(pl, raw)
		case "energy":
			out.energy = c.value(pl, raw, ctx)
		case "machine":
			if m := c.str(pl, raw); m != "" {
				out.machine = c.machineFor(pl, m)
			}
		case "color":
			out.text = c.str(pl, raw)
			if !isColour(out.text) {
				c.ps.addf("%s %q must be #rrggbb", pl, out.text)
			}
		case "name":
			out.text = c.str(pl, raw)
			if len(out.text) > 128 {
				c.ps.addf("%s is too long", pl)
			}
		case "loop":
			if err := json.Unmarshal(raw, &out.loop); err != nil {
				c.ps.addf("%s must be true or false", pl)
			}
		case "title":
			out.tmpl = c.templ(pl, raw, ctx)
		case "data", "args":
			out.data = c.data(pl, raw, ctx)
		case "if":
			out.cond = c.cond(pl, raw, inner)
		case "then":
			out.kids = c.list(pl, raw, inner)
		case "else":
			out.elses = c.list(pl, raw, inner)
		}
	}
	if spec.main == pActions {
		out.kids = c.list(label+"."+verb, raw, inner)
	}
	c.checkTarget(label, verb, spec.name, out, ctx)
	if spec.name == nNpc && out.name != "" {
		if _, ok := c.p.Public.Npcs[out.name]; ok {
			c.checkNpcAction(label, out, a, ctx)
		}
	}
	if verb == "teleport" {
		if out.who == nil && !ctx.player {
			c.ps.addf("%s: teleport has no player here; give \"who\"", label)
		}
		if t := out.tmpl; t != nil && len(t.Exprs()) == 0 && (t.Source() == "" || len(t.Source()) > contract.MaxNodeNameLen) {
			c.ps.addf("%s: teleport %q is not a spawn point name", label, t.Source())
		}
	}
	if verb == "portal" {
		checkPortal(c.ps, label, out.text)
	}
	return out
}

// checkTarget makes sure the verb's main name exists.
func (c *compiler) checkTarget(label, verb string, kind nkind, a *action, ctx ctxInfo) {
	n := a.name
	if kind == nReset {
		c.checkReset(label, a)
		return
	}
	if kind == nNone || n == "" {
		return
	}
	pub := c.p.Public
	var ok bool
	what := ""
	switch kind {
	case nVar:
		_, ok = c.p.varIndex[n]
		what = "a variable (vars or private)"
	case nPlayerVar:
		_, ok = c.p.pvarIndex[n]
		what = "a player variable"
		if verb != "split_players" && ok && a.who == nil && !ctx.player {
			c.ps.addf("%s: %s has no player here; give \"who\"", label, verb)
		}
	case nState:
		if a.machine == nil {
			a.machine = c.machineFor(label, "")
		}
		if a.machine == nil {
			return
		}
		_, ok = a.machine.states[n]
		what = "a state of " + a.machine.name
	case nTimer:
		_, ok = c.p.timerIndex[n]
		what = "in timers"
	case nThing:
		_, ok = pub.Things[n]
		what = "a thing in logic.json"
	case nLight:
		_, ok = pub.Lights[n]
		what = "a light in logic.json"
	case nPortal:
		_, ok = pub.Portals[n]
		what = "a portal in logic.json"
	case nSound:
		_, ok = pub.Sounds[n]
		what = "a sound in logic.json"
	case nPane:
		_, ok = pub.Panes[n]
		what = "a pane in logic.json"
	case nNpc:
		_, ok = pub.Npcs[n]
		what = "an NPC in logic.json"
	case nSet:
		_, ok = pub.Sets[n]
		what = "a set in logic.json"
	case nEmit:
		ok = c.p.emits[n]
		what = "an event some rule listens for (when: emit, name: ...)"
	case nProc:
		var pr *proc
		pr, ok = c.p.procs[n]
		what = "a proc in procs"
		if ok {
			c.checkCall(label, pr, a, ctx)
		}
	}
	if !ok {
		c.ps.addf("%s: %s %q is not %s", label, verb, n, what)
	}
}

// checkCall checks a call's arguments against its proc and notes the call
// for the recursion and depth checks.
func (c *compiler) checkCall(label string, pr *proc, a *action, ctx ctxInfo) {
	known := map[string]bool{}
	for _, n := range pr.args {
		known[n] = true
	}
	for _, kv := range a.data {
		if !known[kv.key] {
			c.ps.addf("%s: %s takes no argument %q (args: %s)", label, pr.name, kv.key, strings.Join(pr.args, ", "))
		}
	}
	if pr.player && !ctx.player {
		c.ps.addf("%s: %s uses the current player and there is none here (use each_player, or a player event)",
			label, pr.name)
	}
	if ctx.proc != "" {
		c.calls[ctx.proc] = append(c.calls[ctx.proc], pr.name)
	}
}

func checkPortal(ps *problems, label, ref string) {
	u, err := url.Parse(ref)
	switch {
	case ref == "" || err != nil:
		ps.addf("%s: portal needs an address", label)
	case u.Scheme != "" && u.Scheme != "https" && u.Scheme != "webspace":
		ps.addf("%s: portal %q must be relative, https: or webspace:", label, ref)
	}
}

func (c *compiler) str(label string, raw json.RawMessage) string {
	var s string
	if err := json.Unmarshal(raw, &s); err != nil {
		c.ps.addf("%s must be text", label)
		return ""
	}
	return s
}

func (c *compiler) value(label string, raw json.RawMessage, ctx ctxInfo) *expr.Expr {
	var s string
	if err := json.Unmarshal(raw, &s); err == nil {
		return c.expr(label, s, ctx)
	}
	var x any
	if err := json.Unmarshal(raw, &x); err != nil {
		c.ps.addf("%s: %v", label, err)
		return nil
	}
	v, err := expr.FromJSON(x, valueLimits)
	if err != nil {
		c.ps.addf("%s: %v", label, err)
		return nil
	}
	return expr.Constant(v)
}

func (c *compiler) cond(label string, raw json.RawMessage, ctx ctxInfo) *expr.Expr {
	s := c.str(label, raw)
	if s == "" {
		return nil
	}
	return c.expr(label, s, ctx)
}

func (c *compiler) templ(label string, raw json.RawMessage, ctx ctxInfo) *expr.Template {
	s := c.str(label, raw)
	return c.template(label, s, ctx)
}

func (c *compiler) vec(label string, raw json.RawMessage, ctx ctxInfo) [3]*expr.Expr {
	var parts []json.RawMessage
	var out [3]*expr.Expr
	if err := json.Unmarshal(raw, &parts); err != nil || len(parts) != 3 {
		c.ps.addf("%s must be [x, y, z]", label)
		return out
	}
	for i, p := range parts {
		out[i] = c.value(fmt.Sprintf("%s[%d]", label, i), p, ctx)
	}
	return out
}

func (c *compiler) path(label string, raw json.RawMessage, ctx ctxInfo) []*expr.Expr {
	var parts []json.RawMessage
	if err := json.Unmarshal(raw, &parts); err != nil || len(parts) == 0 || len(parts) > MaxValueDepth {
		c.ps.addf("%s must be a list of 1 to %d keys or indexes", label, MaxValueDepth)
		return nil
	}
	out := make([]*expr.Expr, len(parts))
	for i, p := range parts {
		out[i] = c.value(fmt.Sprintf("%s[%d]", label, i), p, ctx)
	}
	return out
}

func (c *compiler) data(label string, raw json.RawMessage, ctx ctxInfo) []dataKV {
	var m map[string]json.RawMessage
	if err := json.Unmarshal(raw, &m); err != nil {
		c.ps.addf("%s must be an object", label)
		return nil
	}
	if len(m) > contract.MaxPaneData {
		c.ps.addf("%s has more than %d keys", label, contract.MaxPaneData)
	}
	out := make([]dataKV, 0, len(m))
	for _, k := range sortedKeys(m) {
		checkName(c.ps, label+"."+k, k)
		out = append(out, dataKV{key: k, val: c.value(label+"."+k, m[k], ctx)})
	}
	return out
}

func (c *compiler) list(label string, raw json.RawMessage, ctx ctxInfo) []*action {
	var list []Action
	if err := json.Unmarshal(raw, &list); err != nil {
		c.ps.addf("%s must be a list of actions", label)
		return nil
	}
	return c.actions(label, list, ctx)
}

// checkCanvas makes sure a canvas named by plain text exists (a template
// with {{...}} parts is checked when it runs). changes: the action changes
// that canvas (CanvasNotes), rather than reading it.
func (c *compiler) checkCanvas(label string, t *expr.Template, changes bool) {
	if t == nil {
		return
	}
	if c.p.canvasRuled == nil {
		c.p.canvasRuled = map[string]bool{}
	}
	name := t.Source()
	if len(t.Exprs()) > 0 {
		name = "*"
	}
	if changes {
		c.p.canvasRuled[name] = true
	}
	if name == "*" {
		return
	}
	if _, ok := c.p.Public.Canvases[t.Source()]; !ok {
		c.ps.addf("%s: %q is not a canvas in logic.json", label, t.Source())
	}
}

// checkBlueprint makes sure a blueprint named by a constant is one of the
// space's, and fits a canvas named by plain text (others are checked when
// the action runs).
func (c *compiler) checkBlueprint(label string, x *expr.Expr, canvas *expr.Template) {
	if x == nil {
		return
	}
	v, ok := x.Const()
	ref, text := v.Text()
	if !ok || !text || ref == "" {
		return
	}
	b := c.p.blueprints[ref]
	if b == nil {
		c.ps.addf("%s: %q is not a blueprint (a .vox in %s/)", label, ref, BlueprintDir)
		return
	}
	if canvas == nil || len(canvas.Exprs()) > 0 {
		return
	}
	def, ok := c.p.Public.Canvases[canvas.Source()]
	cp := c.p.canvases[canvas.Source()]
	if ok && cp != nil && (!fits(b, &def) || int(b.top) > cp.colours) {
		c.ps.addf("%s: %s (%v cells, colour %d) does not fit canvas %s (%v cells, %d colours)", label, ref, b.size,
			b.top, canvas.Source(), def.Size, cp.colours)
	}
}
