package pieces

import (
	"fmt"
	"math"
	"slices"
	"strings"
	"unicode"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// ctx is what settings are checked against: the other pieces and spawns.
type ctx struct {
	kinds  map[string]string
	spawns map[string]bool
	game   *game // nil without one
	roles  roles // who the line being checked can be for
}

func isNum(v any) bool {
	f, ok := pyjson.Number(v)
	return ok && !math.IsInf(f, 0) && !math.IsNaN(f)
}

func isInt(v any) bool { _, ok := v.(pyjson.Int); return ok }

// pyStr is a template value as a message shows it (True, 1.0).
func pyStr(v any) string {
	if v == nil {
		return "None"
	}
	return pyjson.ReprValue(v)
}

func intOr(v any, def int) int {
	if n, ok := v.(pyjson.Int); ok {
		return int(n)
	}
	return def
}

func isPoint(v any) bool {
	l, ok := v.([]any)
	if !ok || len(l) != 3 {
		return false
	}
	for _, c := range l {
		if !isNum(c) {
			return false
		}
	}
	return true
}

func strList(v any) []string {
	var out []string
	for _, x := range objList(v) {
		out = append(out, strOf(x))
	}
	return out
}

// value checks one setting against its param and returns it.
func (l *Library) value(p *pyjson.Object, v any, w string, c *ctx, isDefault bool) (any, error) {
	t := strOf(get(p, "type"))
	switch t {
	case "text", "name", "address":
		most := defaultText
		if t == "address" {
			most = 256
		} else if t == "name" {
			most = 24
		}
		most = intOr(get(p, "max_length"), most)
		s, ok := v.(string)
		if !ok || len([]rune(s)) > most {
			return nil, errf("%s is text of at most %d characters", w, most)
		}
		if t == "name" && s != "" && !reLogicName.MatchString(s) {
			return nil, errf("%s is a name: letters, digits and _, starting with a letter", w)
		}
		if t == "address" && (s == "" || strings.IndexFunc(s, unicode.IsSpace) >= 0) {
			return nil, errf("%s is an address without spaces", w)
		}
		if get(p, "charset") == "font" {
			if ch := l.Font.missing(s); ch != "" {
				return nil, errf("%s: block letters have A to Z, 0 to 9 and spaces, not %s", w, pyjson.ReprString(ch))
			}
		}
		return v, nil
	case "number", "int":
		if !isNum(v) || (t == "int" && !isInt(v)) {
			whole := ""
			if t == "int" {
				whole = "whole "
			}
			return nil, errf("%s is a %snumber", w, whole)
		}
		f, _ := pyjson.Number(v)
		lo, hasLo := p.Get("min")
		hi, hasHi := p.Get("max")
		lf, _ := pyjson.Number(lo)
		hf, _ := pyjson.Number(hi)
		if (hasLo && lo != nil && f < lf) || (hasHi && hi != nil && f > hf) {
			return nil, errf("%s is %s to %s", w, pyStr(lo), pyStr(hi))
		}
		return v, nil
	case "bool":
		if _, ok := v.(bool); !ok {
			return nil, errf("%s is true or false", w)
		}
		return v, nil
	case "colour":
		if !reColour.MatchString(strOf(v)) {
			return nil, errf("%s is a colour \"#rrggbb\"", w)
		}
		return v, nil
	case "choice":
		s, ok := v.(string)
		if !ok || !slices.Contains(strList(get(p, "choices")), s) {
			return nil, errf("%s is one of %s", w, strings.Join(strList(get(p, "choices")), ", "))
		}
		return v, nil
	case "point":
		if def, ok := p.Get("default"); v == nil && ok && def == nil {
			return v, nil // none: the template's $if leaves the part out
		}
		if !isPoint(v) {
			return nil, errf("%s is a place [x, y, z] in metres", w)
		}
		return v, nil
	case "points":
		lo, hi := intOr(get(p, "min_items"), 0), intOr(get(p, "max_items"), 64)
		pts, ok := v.([]any)
		if !ok || len(pts) < lo || len(pts) > hi {
			return nil, errf("%s lists %d to %d places", w, lo, hi)
		}
		for j, pt := range pts {
			if !isPoint(pt) {
				return nil, errf("%s[%d] is a place [x, y, z] in metres", w, j)
			}
		}
		return v, nil
	}
	if (t == "spawn" || t == "piece") && v == "" && !isDefault && get(p, "optional") != true {
		what := "piece"
		if t == "spawn" {
			what = "spawn point"
		}
		return nil, errf("%s: pick a %s", w, what)
	}
	switch t {
	case "spawn":
		s, ok := v.(string)
		if !ok {
			return nil, errf("%s names a spawn point", w)
		}
		if s != "" && c != nil && !c.spawns[s] {
			return nil, errf("%s: no spawn point %s (add a spawn point piece or a spawn)", w, pyjson.ReprString(s))
		}
		return v, nil
	case "piece":
		s, ok := v.(string)
		if !ok {
			return nil, errf("%s names another piece", w)
		}
		if s != "" && c != nil {
			kind, ok := c.kinds[s]
			if !ok {
				return nil, errf("%s: no piece %s", w, pyjson.ReprString(s))
			}
			if kinds, ok := p.Get("kinds"); ok && !slices.Contains(strList(kinds), kind) {
				return nil, errf("%s: %s is a %s, not a %s", w, pyjson.ReprString(s), kind,
					strings.Join(strList(kinds), " or "))
			}
			if ev, ok := p.Get("event"); ok && !asObject(get(l.Templates[kind], "events")).Has(strOf(ev)) {
				return nil, errf("%s: nobody can %s a %s", w, strOf(ev), strings.ReplaceAll(kind, "_", " "))
			}
			if a, ok := p.Get("answers"); ok && !slices.Contains(strList(get(l.Templates[kind], "answers")), strOf(a)) {
				return nil, errf("%s: a %s can't %s", w, kind, strings.ReplaceAll(strOf(a), "_", " "))
			}
		}
		return v, nil
	case "avatar":
		if !reAvatar.MatchString(strOf(v)) {
			return nil, errf("%s is a built-in look such as \"builtin:bo\"", w)
		}
		return v, nil
	case "sound":
		s, ok := v.(string)
		if !ok || !slices.Contains(l.Sounds, s) {
			return nil, errf("%s is one of the built-in sounds: %s", w, strings.Join(l.Sounds, ", "))
		}
		return v, nil
	case "picture":
		s, ok := v.(string)
		if !ok || !rePicture.MatchString(s) || (strings.HasPrefix(s, builtinPicture) && !slices.Contains(l.Pictures, s)) {
			return nil, errf("%s is a .png or .jpg in the space's pictures folder, or one of %s", w, strings.Join(l.Pictures, ", "))
		}
		return v, nil
	case "lines":
		lo, hi, most := intOr(get(p, "min_items"), 1), intOr(get(p, "max_items"), 16), intOr(get(p, "max_length"), 160)
		lines, ok := v.([]any)
		bad := !ok || len(lines) < lo || len(lines) > hi
		for _, s := range lines {
			if str, isStr := s.(string); !isStr || len([]rune(str)) > most {
				bad = true
			}
		}
		if bad {
			return nil, errf("%s lists %d to %d lines of at most %d characters", w, lo, hi, most)
		}
		return v, nil
	case "questions":
		return v, checkQuestions(p, v, w)
	case "who", "team":
		return v, l.who(p, v, w, c)
	case "counter":
		return v, checkCounter(p, v, w, c, isDefault)
	}
	return v, l.checkSteps(p, v, w, c)
}

func checkQuestions(p *pyjson.Object, v any, w string) error {
	hi := intOr(get(p, "max_items"), 20)
	qs, ok := v.([]any)
	if !ok || len(qs) < 1 || len(qs) > hi {
		return errf("%s lists 1 to %d questions", w, hi)
	}
	for j, qv := range qs {
		qw := fmt.Sprintf("%s[%d]", w, j)
		q, _ := qv.(*pyjson.Object)
		if q == nil || q.Len() != 3 || !q.Has("q") || !q.Has("answers") || !q.Has("correct") {
			return errf("%s is {\"q\", \"answers\", \"correct\"}", qw)
		}
		text, isStr := get(q, "q").(string)
		if n := len([]rune(text)); !isStr || n < 1 || n > 160 {
			return errf("%s.q is a question of 1 to 160 characters", qw)
		}
		a, isList := get(q, "answers").([]any)
		bad := !isList || len(a) < 2 || len(a) > 4
		for _, s := range a {
			str, isStr := s.(string)
			if n := len([]rune(str)); !isStr || n < 1 || n > 60 {
				bad = true
			}
		}
		if bad {
			return errf("%s.answers lists 2 to 4 answers of 1 to 60 characters", qw)
		}
		c, isI := get(q, "correct").(pyjson.Int)
		if !isI || c < 0 || int(c) >= len(a) {
			return errf("%s.correct is the number of the right answer, from 0", qw)
		}
	}
	return nil
}

// checkCounter checks the name of one of the game's counters.
func checkCounter(p *pyjson.Object, v any, w string, c *ctx, isDefault bool) error {
	s, ok := v.(string)
	switch {
	case !ok || (s == "" && !isDefault && get(p, "optional") != true):
		return errf("%s: pick a counter", w)
	case c == nil || s == "":
		return nil
	case c.game == nil || c.game.counter(s) == nil:
		return errf("%s: the game has no counter %s", w, pyjson.ReprString(s))
	case c.game.counter(s).each && !c.roles.player && get(p, "player") != true:
		return errf("%s: each person has their own %s, and nobody is there when this happens", w, pyjson.ReprString(s))
	}
	return nil
}

// eventLines are a steps setting's If and Then lines: a list is Then lines
// alone, {"if": [...], "then": [...]} has both.
func eventLines(v any) (ifs, then []any, ok bool) {
	if o, isObj := v.(*pyjson.Object); isObj {
		ifs, okIf := get(o, "if").([]any)
		then, okThen := get(o, "then").([]any)
		return ifs, then, okThen && (okIf || !o.Has("if")) && unknownKey(o, []string{"if", "then"}) == ""
	}
	then, ok = v.([]any)
	return nil, then, ok
}

func (l *Library) checkSteps(p *pyjson.Object, v any, w string, c *ctx) error {
	hi := intOr(get(p, "max_items"), contract.MaxPieceSteps)
	ifs, then, ok := eventLines(v)
	if !ok || len(then) > hi || len(ifs) > contract.MaxPieceIfs {
		return errf("%s lists at most %d steps (or {\"if\", \"then\"} with at most %d If lines)", w, hi, contract.MaxPieceIfs)
	}
	player := get(p, "player") == true
	wThen := w
	if _, isObj := v.(*pyjson.Object); isObj {
		wThen = w + ".then"
	}
	return l.checkLines(ifs, then, w, wThen, c, roles{player: player, team: player && c != nil && c.game != nil})
}

// settings are a piece's settings with the defaults filled in, checked.
func (l *Library) settings(t, piece *pyjson.Object, w string, c *ctx) (*pyjson.Object, error) {
	given := pyjson.NewObject()
	if v, ok := piece.Get("settings"); ok {
		o, isObj := v.(*pyjson.Object)
		if !isObj {
			return nil, errf("%s.settings must be an object", w)
		}
		given = o
	}
	var names []string
	params := map[string]*pyjson.Object{}
	for _, pv := range objList(get(t, "params")) {
		p := pv.(*pyjson.Object)
		names = append(names, strOf(get(p, "name")))
		params[strOf(get(p, "name"))] = p
	}
	if k := unknownKey(given, names); k != "" {
		return nil, errf("%s.settings: a %s has no setting %s", w, strOf(get(t, "kind")), pyjson.ReprString(k))
	}
	out := pyjson.NewObject()
	for _, name := range names {
		p := params[name]
		v, ok := given.Get(name)
		if !ok {
			v = clone(get(p, "default"))
		}
		v, err := l.value(p, v, w+".settings."+name, c, false)
		if err != nil {
			return nil, err
		}
		out.Set(name, v)
	}
	return out, nil
}

// clone is a deep copy of a JSON value.
func clone(v any) any {
	switch x := v.(type) {
	case []any:
		out := make([]any, len(x))
		for i := range x {
			out[i] = clone(x[i])
		}
		return out
	case *pyjson.Object:
		out := pyjson.NewObject()
		for _, k := range x.Keys() {
			out.Set(k, clone(get(x, k)))
		}
		return out
	}
	return v
}
