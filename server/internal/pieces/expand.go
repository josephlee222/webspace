package pieces

import (
	"fmt"
	"io/fs"
	"math"
	"slices"
	"sort"
	"strconv"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// Expansion is a source with its pieces expanded: Doc has the pieces'
// entries added (and no pieces or editor keys), Models the generated .vox
// files the builder reads (never written), Files what the build writes
// beside space.json (pane documents, sounds, data files, logic/pieces.json
// and, when the source has none, logic/rules.json).
type Expansion struct {
	Doc    *pyjson.Object
	Models map[string][]byte
	Files  map[string][]byte
	MinApp string
}

// FileNames lists Files in order.
func (e *Expansion) FileNames() []string {
	out := make([]string, 0, len(e.Files))
	for k := range e.Files {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

// missing is what a $if without else gives: the item or key is left out.
type missing struct{}

type entry struct {
	piece, t, settings *pyjson.Object
}

func version(v string) [3]int {
	var out [3]int
	for i, p := range strings.SplitN(v, ".", 3) {
		out[i], _ = strconv.Atoi(p)
	}
	return out
}

func newer(a, b string) bool {
	va, vb := version(a), version(b)
	return slices.Compare(va[:], vb[:]) > 0
}

// Check checks pieces[] (kinds, names, places, settings) and game; Expand
// does too.
func (l *Library) Check(doc *pyjson.Object) error {
	_, _, err := l.entries(doc)
	return err
}

// spawnKinds are the pieces that are also spawn points.
var spawnKinds = []string{"spawn", "team_start", "checkpoint"}

func (l *Library) entries(doc *pyjson.Object) ([]entry, *game, error) {
	g, err := parseGame(doc)
	if err != nil {
		return nil, nil, err
	}
	raw, has := doc.Get("pieces")
	list, ok := raw.([]any)
	if has && (!ok || len(list) > contract.MaxPieces) {
		return nil, nil, errf("pieces lists at most %d pieces", contract.MaxPieces)
	}
	c := &ctx{kinds: map[string]string{}, spawns: map[string]bool{}, game: g}
	for _, s := range objList(get(doc, "spawns")) {
		if o, ok := s.(*pyjson.Object); ok {
			if n, ok := get(o, "name").(string); ok {
				c.spawns[n] = true
			}
		}
	}
	for _, pv := range list {
		if p, ok := pv.(*pyjson.Object); ok {
			n, _ := get(p, "name").(string)
			k, _ := get(p, "kind").(string)
			c.kinds[n] = k
			if slices.Contains(spawnKinds, k) {
				c.spawns[n] = true
			}
		}
	}
	names := map[string]bool{}
	zones := 0
	var out []entry
	for i, pv := range list {
		w := fmt.Sprintf("pieces[%d]", i)
		piece, ok := pv.(*pyjson.Object)
		if !ok {
			return nil, nil, errf("%s must be an object", w)
		}
		if k := unknownKey(piece, []string{"kind", "name", "position", "yaw", "settings"}); k != "" {
			return nil, nil, errf("%s: unknown key %s", w, pyjson.ReprString(k))
		}
		kind, _ := get(piece, "kind").(string)
		t, ok := l.Templates[kind]
		if !ok {
			return nil, nil, errf("%s.kind %s is not in the piece library (made by a newer kit?)", w, pyjson.ReprValue(get(piece, "kind")))
		}
		name, isStr := get(piece, "name").(string)
		if !isStr || !reLogicName.MatchString(name) || len(name) > contract.MaxPieceName {
			return nil, nil, errf("%s.name is letters, digits and _, starting with a letter, at most %d long", w, contract.MaxPieceName)
		}
		if names[name] {
			return nil, nil, errf("%s.name %s is used twice", w, pyjson.ReprString(name))
		}
		names[name] = true
		if g != nil && (name == "game" || strings.HasPrefix(name, "game_") || strings.HasPrefix(name, "count_")) {
			return nil, nil, errf("%s.name: names in a game can't be game or start with game_ or count_", w)
		}
		if get(t, "game") == true && g == nil {
			return nil, nil, errf("%s: a %s is for a game (add \"game\" to voxspace.json)", w, strings.ReplaceAll(kind, "_", " "))
		}
		if kind == "zone" {
			if zones++; zones > contract.MaxGameZones {
				return nil, nil, errf("%s: at most %d zones", w, contract.MaxGameZones)
			}
		}
		w = fmt.Sprintf("pieces[%d] (%s)", i, name)
		if !isPoint(get(piece, "position")) {
			return nil, nil, errf("%s.position must be [x, y, z] in metres", w)
		}
		yaw, ok := piece.Get("yaw")
		if !ok {
			yaw = pyjson.Int(0)
		}
		y, _ := pyjson.Number(yaw)
		if !isNum(yaw) || y < -360 || y > 360 {
			return nil, nil, errf("%s.yaw is degrees, -360 to 360", w)
		}
		if n, _ := pyjson.Number(get(t, "yaw_step")); n == 90 && math.Mod(y, 90) != 0 {
			return nil, nil, errf("%s.yaw: a %s turns in quarter turns (0, 90, 180 or 270)", w, kind)
		}
		s, err := l.settings(t, piece, w, c)
		if err != nil {
			return nil, nil, err
		}
		if g != nil && kind == "pickup" {
			if err := checkPickup(g, s, w); err != nil {
				return nil, nil, err
			}
		}
		out = append(out, entry{piece, t, s})
	}
	if g != nil {
		if err := l.checkRules(g, c); err != nil {
			return nil, nil, err
		}
	}
	return out, g, nil
}

// homeSpawn is where everyone starts: manifest.spawn, else the first spawn
// point that is not a team's or a checkpoint.
func homeSpawn(doc *pyjson.Object, entries []entry) string {
	if s := strOf(get(asObject(get(doc, "manifest")), "spawn")); s != "" {
		return s
	}
	for _, s := range objList(get(doc, "spawns")) {
		if n := strOf(get(asObject(s), "name")); n != "" {
			return n
		}
	}
	for _, kind := range spawnKinds {
		for _, en := range entries {
			if get(en.piece, "kind") == kind {
				return strOf(get(en.piece, "name"))
			}
		}
	}
	return ""
}

// turn is cos and sin of yaw degrees, exact on quarter turns.
func turn(yaw float64) (float64, float64) {
	if math.Mod(yaw, 90) == 0 {
		q := int(math.RoundToEven(yaw/90)) % 4
		if q < 0 {
			q += 4
		}
		cs := [4][2]float64{{1, 0}, {0, 1}, {-1, 0}, {0, -1}}[q]
		return cs[0], cs[1]
	}
	a := yaw * math.Pi / 180
	return math.Cos(a), math.Sin(a)
}

// rotate turns an offset by yaw about +Y (Godot's rotation: +X turns to -Z).
func rotate(d [3]float64, yaw float64) [3]float64 {
	c, s := turn(yaw)
	// Products are rounded before the sums (no fused
	// multiply-add on any CPU).
	return [3]float64{float64(d[0]*c) + float64(d[2]*s), d[1], float64(d[2]*c) - float64(d[0]*s)}
}

func normYaw(v float64) float64 {
	for v >= 360 {
		v -= 360
	}
	for v < 0 {
		v += 360
	}
	return v
}

func isOp(k string) bool { return strings.HasPrefix(k, "$") && !strings.HasPrefix(k, "${") }

func text(v any, w string) (string, error) {
	switch x := v.(type) {
	case bool:
		if x {
			return "true", nil
		}
		return "false", nil
	case string:
		return x, nil
	case pyjson.Int:
		return strconv.FormatInt(int64(x), 10), nil
	case pyjson.Float:
		return pyjson.Repr(float64(x)), nil
	}
	return "", errf("%s: a list or object can't go inside text", w)
}

type env map[string]any

func (e env) with(kv ...any) env {
	out := make(env, len(e)+len(kv)/2)
	for k, v := range e {
		out[k] = v
	}
	for i := 0; i+1 < len(kv); i += 2 {
		out[kv[i].(string)] = kv[i+1]
	}
	return out
}

type expander struct {
	lib    *Library
	w      string
	pos    [3]float64
	yaw    float64
	name   string
	models map[string][]byte
	extra  []any
	base   env
	game   *game
	kinds  map[string]string // every piece's kind
}

func (x *expander) lookup(p string, e env) (any, error) {
	parts := strings.Split(p, ".")
	v, ok := e[parts[0]]
	if !ok {
		return nil, errf("%s: the template uses ${%s}, which it does not have", x.w, p)
	}
	for _, part := range parts[1:] {
		l, isList := v.([]any)
		o, isObj := v.(*pyjson.Object)
		idx, err := strconv.Atoi(part)
		digits := err == nil && strings.Trim(part, "0123456789") == ""
		switch {
		case part == "count" && isList:
			v = pyjson.Int(len(l))
		case isList && digits && idx < len(l):
			v = l[idx]
		case isObj && o.Has(part):
			v = get(o, part)
		default:
			return nil, errf("%s: ${%s} has no %s", x.w, p, pyjson.ReprString(part))
		}
	}
	return clone(v), nil
}

func (x *expander) str(s string, e env) (any, error) {
	if m := reFull.FindStringSubmatch(s); m != nil {
		return x.lookup(m[1], e)
	}
	if !strings.Contains(s, "${") {
		return s, nil
	}
	var err error
	out := rePart.ReplaceAllStringFunc(s, func(m string) string {
		if err != nil {
			return ""
		}
		v, e2 := x.lookup(m[2:len(m)-1], e)
		if e2 != nil {
			err = e2
			return ""
		}
		t, e2 := text(v, x.w)
		if e2 != nil {
			err = e2
		}
		return t
	})
	return out, err
}

func (x *expander) point(v any, e env, what string) ([3]float64, error) {
	v, err := x.value(v, e)
	if err != nil {
		return [3]float64{}, err
	}
	if !isPoint(v) {
		return [3]float64{}, errf("%s: %s needs [x, y, z]", x.w, what)
	}
	l := v.([]any)
	var out [3]float64
	for k := range 3 {
		out[k], _ = pyjson.Number(l[k])
	}
	return out, nil
}

func floats(v ...float64) []any {
	out := make([]any, len(v))
	for i, f := range v {
		out[i] = pyjson.Float(pyjson.RF(f))
	}
	return out
}

func (x *expander) op(d *pyjson.Object, e env) (any, error) {
	switch {
	case d.Has("$at"):
		off, err := x.point(get(d, "$at"), e, "$at")
		if err != nil {
			return nil, err
		}
		if d.Has("from") {
			base, err := x.point(get(d, "from"), e, "$at from")
			if err != nil {
				return nil, err
			}
			return floats(base[0]+off[0], base[1]+off[1], base[2]+off[2]), nil
		}
		o := rotate(off, x.yaw)
		return floats(x.pos[0]+o[0], x.pos[1]+o[1], x.pos[2]+o[2]), nil
	case d.Has("$dir"):
		off, err := x.point(get(d, "$dir"), e, "$dir")
		if err != nil {
			return nil, err
		}
		o := rotate(off, x.yaw)
		return floats(o[0], o[1], o[2]), nil
	case d.Has("$box"):
		bv, err := x.value(get(d, "$box"), e)
		if err != nil {
			return nil, err
		}
		b, ok := bv.([]any)
		if !ok || len(b) != 2 {
			return nil, errf("%s: $box needs [[x, y, z], [x, y, z]]", x.w)
		}
		lo, err := x.point(b[0], e, "$box")
		if err != nil {
			return nil, err
		}
		hi, err := x.point(b[1], e, "$box")
		if err != nil {
			return nil, err
		}
		var xs, zs []float64
		var y0, y1 float64
		if d.Has("from") {
			base, err := x.point(get(d, "from"), e, "$box from")
			if err != nil {
				return nil, err
			}
			for _, cx := range []float64{lo[0], hi[0]} {
				for range 2 {
					xs = append(xs, pyjson.RF(base[0]+cx))
				}
			}
			for range 2 {
				for _, cz := range []float64{lo[2], hi[2]} {
					zs = append(zs, pyjson.RF(base[2]+cz))
				}
			}
			y0, y1 = pyjson.RF(base[1]+lo[1]), pyjson.RF(base[1]+hi[1])
		} else {
			for _, cx := range []float64{lo[0], hi[0]} {
				for _, cz := range []float64{lo[2], hi[2]} {
					p := rotate([3]float64{cx, 0, cz}, x.yaw)
					xs = append(xs, pyjson.RF(x.pos[0]+p[0]))
					zs = append(zs, pyjson.RF(x.pos[2]+p[2]))
				}
			}
			y0, y1 = pyjson.RF(x.pos[1]+lo[1]), pyjson.RF(x.pos[1]+hi[1])
		}
		return pyjson.NewObject("lo", floats(slices.Min(xs), y0, slices.Min(zs)),
			"hi", floats(slices.Max(xs), y1, slices.Max(zs))), nil
	case d.Has("$yaw"):
		dv, err := x.value(get(d, "$yaw"), e)
		if err != nil {
			return nil, err
		}
		f, ok := pyjson.Number(dv)
		if !ok {
			return nil, errf("%s: $yaw takes a number", x.w)
		}
		return pyjson.Float(pyjson.RF(normYaw(x.yaw + f))), nil
	case d.Has("$sum") || d.Has("$mul") || d.Has("$max"):
		key := "$sum"
		for _, k := range []string{"$mul", "$max"} {
			if d.Has(k) {
				key = k
			}
		}
		iv, err := x.value(get(d, key), e)
		if err != nil {
			return nil, err
		}
		items, ok := iv.([]any)
		if !ok || len(items) == 0 {
			return nil, errf("%s: $sum, $mul and $max take a list of numbers", x.w)
		}
		for _, it := range items {
			if !isNum(it) {
				return nil, errf("%s: $sum, $mul and $max take a list of numbers", x.w)
			}
		}
		acc, _ := pyjson.Number(items[0])
		for _, it := range items[1:] {
			f, _ := pyjson.Number(it)
			switch key {
			case "$sum":
				acc = acc + f
			case "$mul":
				acc = float64(acc * f)
			default:
				acc = max(acc, f)
			}
		}
		return pyjson.Float(pyjson.RF(acc)), nil
	case d.Has("$if"):
		v, err := x.lookup(strOf(get(d, "$if")), e)
		if err != nil {
			return nil, err
		}
		var hit bool
		switch {
		case d.Has("is"):
			want, err := x.value(get(d, "is"), e)
			if err != nil {
				return nil, err
			}
			hit = pyjson.Equal(v, want)
		case d.Has("not"):
			want, err := x.value(get(d, "not"), e)
			if err != nil {
				return nil, err
			}
			hit = !pyjson.Equal(v, want)
		default:
			hit = pyjson.Truthy(v)
		}
		if hit {
			if d.Has("then") {
				return x.value(get(d, "then"), e)
			}
			return true, nil
		}
		if d.Has("else") {
			return x.value(get(d, "else"), e)
		}
		return missing{}, nil
	case d.Has("$lookup"):
		kv, err := x.lookup(strOf(get(d, "$lookup")), e)
		if err != nil {
			return nil, err
		}
		key, err := text(kv, x.w)
		if err != nil {
			return nil, err
		}
		table, _ := get(d, "in").(*pyjson.Object)
		if table == nil || !table.Has(key) {
			return nil, errf("%s: $lookup %s has no %s", x.w, strOf(get(d, "$lookup")), pyjson.ReprString(key))
		}
		return x.value(get(table, key), e)
	case d.Has("$round"):
		v, err := x.value(get(d, "$round"), e)
		if err != nil {
			return nil, err
		}
		f, ok := pyjson.Number(v)
		if !ok {
			return nil, errf("%s: $round takes a number", x.w)
		}
		return pyjson.Int(math.Floor(f + 0.5)), nil
	case d.Has("$event"):
		// What another piece calls something that happens at it, as a rule's
		// when and filter.
		of := strOf(e[strOf(get(d, "of"))])
		ev, ok := asObject(get(x.lib.Templates[x.kinds[of]], "events")).Get(strOf(get(d, "$event")))
		if !ok {
			return nil, errf("%s: %s has no %s", x.w, of, strOf(get(d, "$event")))
		}
		return x.value(ev, env{"name": of})
	case d.Has("$library"):
		rel, err := x.value(get(d, "$library"), e)
		if err != nil {
			return nil, err
		}
		return x.lib.File(strOf(rel))
	}
	return nil, errf("%s: unknown operator %s", x.w, pyjson.ReprString(d.Keys()[0]))
}

func (x *expander) value(v any, e env) (any, error) {
	switch t := v.(type) {
	case string:
		return x.str(t, e)
	case []any:
		return x.list(t, e)
	case *pyjson.Object:
		for _, k := range t.Keys() {
			if isOp(k) && k != "$model" {
				return x.op(t, e)
			}
		}
		out := pyjson.NewObject()
		for _, k := range t.Keys() {
			if k == "$model" {
				continue
			}
			val, err := x.value(get(t, k), e)
			if err != nil {
				return nil, err
			}
			if _, gone := val.(missing); gone {
				continue
			}
			key, err := x.str(k, e)
			if err != nil {
				return nil, err
			}
			ks, ok := key.(string)
			if !ok {
				return nil, errf("%s: a key must be text", x.w)
			}
			out.Set(ks, val)
		}
		if t.Has("$model") {
			name := "model"
			if n, ok := get(out, "name").(string); ok {
				name = n
			}
			spec, err := x.value(get(t, "$model"), e)
			if err != nil {
				return nil, err
			}
			fields, err := makeModel(x.lib.Font, spec, ModelsDir+"/"+x.name+"/"+name+".vox", x.models, x.w)
			if err != nil {
				return nil, err
			}
			for _, k := range fields.Keys() {
				out.Set(k, get(fields, k))
			}
		}
		return out, nil
	}
	return clone(v), nil
}

func (x *expander) list(items []any, e env) ([]any, error) {
	out := []any{}
	for _, item := range items {
		if o, ok := item.(*pyjson.Object); ok && o.Has("$each") {
			vs, err := x.lookup(strOf(get(o, "$each")), e)
			if err != nil {
				return nil, err
			}
			values, ok := vs.([]any)
			if !ok {
				return nil, errf("%s: $each %s is not a list", x.w, strOf(get(o, "$each")))
			}
			as := "item"
			if a, ok := get(o, "as").(string); ok {
				as = a
			}
			for i, v := range values {
				val, err := x.value(get(o, "do"), e.with(as, v, "i", pyjson.Int(i), "n", pyjson.Int(i+1)))
				if err != nil {
					return nil, err
				}
				if _, gone := val.(missing); !gone {
					out = append(out, val)
				}
			}
			continue
		}
		if o, ok := item.(*pyjson.Object); ok && o.Has("$steps") {
			s, err := x.steps(strOf(get(o, "$steps")), e)
			if err != nil {
				return nil, err
			}
			out = append(out, s...)
			continue
		}
		val, err := x.value(item, e)
		if err != nil {
			return nil, err
		}
		if _, gone := val.(missing); !gone {
			out = append(out, val)
		}
	}
	return out, nil
}

func (x *expander) steps(param string, e env) ([]any, error) {
	sv, err := x.lookup(param, e)
	if err != nil {
		return nil, err
	}
	player, _ := e["$player_"+param].(bool)
	ifs, then, _ := eventLines(sv)
	return x.block(ifs, then, player, "")
}

func mergeMap(into *pyjson.Object, items any, what, w string) error {
	o, ok := items.(*pyjson.Object)
	if !ok {
		return errf("%s: %s must be an object", w, what)
	}
	for _, k := range o.Keys() {
		v := get(o, k)
		if old, has := into.Get(k); has && !pyjson.Equal(old, v) {
			return errf("%s: %s %s is made twice (another piece or the source has it)", w, what, pyjson.ReprString(k))
		}
		into.Set(k, v)
	}
	return nil
}

func objOf(o *pyjson.Object, k string) *pyjson.Object {
	v, ok := o.Get(k)
	if !ok {
		v = pyjson.NewObject()
		o.Set(k, v)
	}
	return v.(*pyjson.Object)
}

// FileBytes is a file of a piece's build: bytes as they are, anything else
// as JSON (json.dumps(v, indent=2) and a newline).
func FileBytes(v any) []byte {
	if b, ok := v.([]byte); ok {
		return b
	}
	return append(pyjson.Indent(v, 2), '\n')
}

// Expand returns the source with its pieces expanded. src is the source
// folder (for its own logic/rules.json); nil when there is none.
func (l *Library) Expand(doc *pyjson.Object, src fs.FS) (*Expansion, error) {
	out := clone(doc).(*pyjson.Object)
	out.Delete("pieces")
	out.Delete("editor")
	for _, p := range objList(get(out, "props")) {
		if o, ok := p.(*pyjson.Object); ok {
			o.Delete("stamp")
		}
	}
	exp := &Expansion{Doc: out, Models: map[string][]byte{}, Files: map[string][]byte{}}
	if !pyjson.Truthy(get(doc, "pieces")) && !doc.Has("game") {
		return exp, nil
	}
	entries, g, err := l.entries(doc)
	if err != nil {
		return nil, err
	}
	out.Delete("game")
	m := &merger{doc: out, logic: objOf(out, "logic"), rules: pyjson.NewObject(), files: pyjson.NewObject()}
	minApp := ""
	needs := func(v string) {
		if v != "" && (minApp == "" || newer(v, minApp)) {
			minApp = v
		}
	}
	home := homeSpawn(doc, entries)
	kinds := map[string]string{}
	common := env{"in_game": g != nil, "teams": []any{}, "team_colours": teamColours(g), "home": home}
	if g != nil {
		common["teams"] = g.strings(func(t team) string { return t.name })
		common["game_title"], common["game_seconds"], common["game_players"] = g.title, g.seconds, pyjson.Int(g.players)
		if g.title == "" {
			common["game_title"] = "Scores"
		}
		rows := make([]string, len(g.teams))
		for i := range rows {
			rows[i] = fmt.Sprintf("[game_names[%d], game_scores[%d]]", i, i)
		}
		common["team_rows"] = "[" + strings.Join(rows, ", ") + "]"
	}
	used := map[string]bool{}
	var parts []string // shared parts in the order they are first needed
	use := func(names ...string) {
		for _, n := range names {
			if !used[n] {
				used[n] = true
				parts = append(parts, n)
			}
		}
	}
	for _, en := range entries {
		kinds[strOf(get(en.piece, "name"))] = strOf(get(en.piece, "kind"))
	}
	for _, en := range entries {
		name := strOf(get(en.piece, "name"))
		w := "piece " + name
		pos := get(en.piece, "position").([]any)
		yawV, ok := en.piece.Get("yaw")
		if !ok {
			yawV = pyjson.Int(0)
		}
		x := &expander{lib: l, w: w, name: name, models: exp.Models, game: g, kinds: kinds}
		x.yaw, _ = pyjson.Number(yawV)
		for k := range 3 {
			x.pos[k], _ = pyjson.Number(pos[k])
		}
		x.base = env{"name": name, "kind": get(en.piece, "kind"), "x": pos[0], "y": pos[1], "z": pos[2],
			"yaw": yawV, "position": clone(pos)}.merge(common)
		for _, k := range en.settings.Keys() {
			x.base[k] = get(en.settings, k)
		}
		e := x.lineEnv(en.t, en.settings, false)
		for _, pv := range objList(get(en.t, "params")) {
			p := pv.(*pyjson.Object)
			if get(p, "type") == "steps" {
				e["$player_"+strOf(get(p, "name"))] = get(p, "player") == true
			}
		}
		if vals, ok := get(en.t, "values").(*pyjson.Object); ok {
			for _, k := range vals.Keys() {
				v, err := x.value(get(vals, k), e)
				if err != nil {
					return nil, err
				}
				e[k] = v
			}
		}
		first, err := x.value(get(en.t, "build"), e)
		if err != nil {
			return nil, err
		}
		needs(strOf(get(en.t, "min_app")))
		use(strList(get(en.t, "uses"))...)
		if err := m.add(w, append([]any{first}, x.extra...)); err != nil {
			return nil, err
		}
	}
	if g != nil {
		needs(GameMinApp)
		use("back")
	}
	if len(parts) > 0 && home == "" {
		return nil, errf("add a spawn point: people start there and go back to it")
	}
	x := &expander{lib: l, w: "game", name: "game", models: exp.Models, game: g, kinds: kinds, base: common.with("name", "game")}
	for _, n := range parts {
		e := x.base.with()
		if g != nil {
			e.merge(g.env(entries, home))
		}
		part, err := x.value(get(l.Shared[n], "build"), e)
		if err != nil {
			return nil, err
		}
		if err := m.add("library part "+n, []any{part}); err != nil {
			return nil, err
		}
	}
	if g != nil {
		made, err := l.gameParts(g, x, entries, home)
		if err != nil {
			return nil, err
		}
		if err := m.add("game", append(made, x.extra...)); err != nil {
			return nil, err
		}
	}
	setHome(out, entries, home)
	logic, rules, files := m.logic, m.rules, m.files
	if minApp != "" {
		old := strOf(get(logic, "min_app"))
		if old == "" || newer(minApp, old) {
			logic.Set("min_app", minApp)
		}
	}
	if logic.Len() == 0 {
		out.Delete("logic")
	}
	exp.MinApp = minApp
	for _, k := range files.Keys() {
		exp.Files[k] = FileBytes(get(files, k))
	}
	if rules.Len() > 0 {
		rd := pyjson.NewObject("format", RulesFormat)
		for _, k := range rulesOrder {
			if v := get(rules, k); pyjson.Truthy(v) {
				rd.Set(k, v)
			}
		}
		exp.Files["logic/"+PiecesRules] = FileBytes(rd)
		var own []byte
		var haveOwn bool
		if src != nil {
			if data, err := fs.ReadFile(src, RulesFile); err == nil {
				own, haveOwn = data, true
			}
		}
		if haveOwn {
			included := false
			if v, err := pyjson.Parse(own); err == nil {
				if o, ok := v.(*pyjson.Object); ok {
					for _, it := range objList(get(o, "include")) {
						if it == PiecesRules {
							included = true
						}
					}
				}
			}
			if !included {
				return nil, errf("%s must list \"%s\" in include, so the pieces' rules run", RulesFile, PiecesRules)
			}
		} else {
			exp.Files[RulesFile] = FileBytes(pyjson.NewObject("format", RulesFormat, "include", []any{PiecesRules}))
		}
	}
	return exp, nil
}

// teamColours are the game's team colours, and the usual ones after them.
func teamColours(g *game) []any {
	out := make([]any, len(defaultTeamColours))
	for i, c := range defaultTeamColours {
		out[i] = c
		if g != nil && i < len(g.teams) {
			out[i] = g.teams[i].colour
		}
	}
	return out
}

// setHome names home as where everyone arrives when the space's first spawn
// point is a team's start or a checkpoint.
func setHome(doc *pyjson.Object, entries []entry, home string) {
	first := ""
	if l := objList(get(doc, "spawns")); len(l) > 0 {
		first = strOf(get(asObject(l[0]), "name"))
	}
	if first == home || home == "" || strOf(get(asObject(get(doc, "manifest")), "spawn")) != "" {
		return
	}
	for _, en := range entries {
		if get(en.piece, "name") == first && get(en.piece, "kind") != "spawn" {
			objOf(doc, "manifest").Set("spawn", home)
			return
		}
	}
}

// merger adds what pieces and the game build to the source.
type merger struct {
	doc, logic, rules, files *pyjson.Object
}

func (m *merger) add(w string, parts []any) error {
	for _, pv := range parts {
		part, ok := pv.(*pyjson.Object)
		if !ok {
			return errf("%s: a build must be an object", w)
		}
		for _, k := range ListKeys {
			if v, ok := part.Get(k); ok {
				cur, has := m.doc.Get(k)
				if !has {
					cur = []any{}
				}
				m.doc.Set(k, append(cur.([]any), objList(v)...))
			}
		}
		if err := m.addLogic(w, asObject(get(part, "logic"))); err != nil {
			return err
		}
		if nav, ok := part.Get("nav"); ok && !m.doc.Has("nav") {
			m.doc.Set("nav", nav)
		}
		if err := m.addRules(w, asObject(get(part, "rules"))); err != nil {
			return err
		}
		if fv, ok := part.Get("files"); ok {
			if err := mergeFiles(m.files, fv, w); err != nil {
				return err
			}
		}
	}
	return nil
}

func (m *merger) addLogic(w string, lo *pyjson.Object) error {
	for _, k := range lo.Keys() {
		v := get(lo, k)
		switch {
		case k == "hud":
			if len(objList(v)) == 0 {
				continue
			}
			cur, has := m.logic.Get("hud")
			if !has {
				cur = []any{}
			}
			m.logic.Set("hud", append(cur.([]any), objList(v)...))
		case k == "game":
			if m.logic.Has("game") {
				return errf("logic.game and game can't both be there: game writes it")
			}
			m.logic.Set("game", v)
		case slices.Contains(logicSections, k):
			if err := mergeMap(objOf(m.logic, k), v, "logic."+k, w); err != nil {
				return err
			}
		default:
			return errf("%s: logic.%s can't come from a piece", w, k)
		}
	}
	return nil
}

func (m *merger) addRules(w string, ro *pyjson.Object) error {
	for _, k := range ro.Keys() {
		v := get(ro, k)
		switch {
		case slices.Contains(rulesMaps, k):
			if err := mergeMap(objOf(m.rules, k), v, "rules "+k, w); err != nil {
				return err
			}
		case slices.Contains(rulesLists, k):
			lst := objList(get(m.rules, k))
			if lst == nil {
				lst = []any{}
			}
			for _, it := range objList(v) {
				if !slices.ContainsFunc(lst, func(a any) bool { return pyjson.Equal(a, it) }) {
					lst = append(lst, it)
				}
			}
			m.rules.Set(k, lst)
		case k == "rules":
			cur, has := m.rules.Get("rules")
			if !has {
				cur = []any{}
			}
			lst := cur.([]any)
			for _, r := range objList(v) {
				// A button nobody gave steps does nothing by itself: a game's
				// rules may listen for it.
				if len(objList(get(asObject(r), "do"))) > 0 {
					lst = append(lst, r)
				}
			}
			m.rules.Set("rules", lst)
		default:
			return errf("%s: rules.%s can't come from a piece", w, k)
		}
	}
	return nil
}

// mergeFiles adds a build's files; bytes ($library) compare as bytes.
func mergeFiles(into *pyjson.Object, fv any, w string) error {
	o, ok := fv.(*pyjson.Object)
	if !ok {
		return errf("%s: files must be an object", w)
	}
	for _, k := range o.Keys() {
		v := get(o, k)
		if old, has := into.Get(k); has {
			ob, oIsBytes := old.([]byte)
			nb, nIsBytes := v.([]byte)
			same := oIsBytes == nIsBytes && ((oIsBytes && string(ob) == string(nb)) || (!oIsBytes && pyjson.Equal(old, v)))
			if !same {
				return errf("%s: file %s is made twice (another piece or the source has it)", w, pyjson.ReprString(k))
			}
		}
		into.Set(k, v)
	}
	return nil
}
