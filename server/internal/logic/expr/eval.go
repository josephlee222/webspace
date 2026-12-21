package expr

import (
	"math"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/josephlee222/webspace/server/internal/contract"
)

// Env gives an expression its names. Lookup gets a whole name path, such
// as ["player", "score"]; the expression handles any indexing after it.
type Env interface {
	Lookup(path []string) (Value, error)
}

// Func is a function expressions may call. Max < 0 means any number of
// arguments from Min up.
type Func struct {
	Min, Max int
	Fn       func(env Env, args []Value) (Value, error)
}

func (f *Func) arity() string {
	switch {
	case f.Max < 0:
		return strconv.Itoa(f.Min) + " or more arguments"
	case f.Min == f.Max && f.Min == 1:
		return "1 argument"
	case f.Min == f.Max:
		return strconv.Itoa(f.Min) + " arguments"
	}
	return strconv.Itoa(f.Min) + " to " + strconv.Itoa(f.Max) + " arguments"
}

// Builtins are the functions every expression may call.
var Builtins = map[string]*Func{
	"len": {1, 1, func(_ Env, a []Value) (Value, error) {
		switch a[0].k {
		case Text:
			return NumValue(float64(utf8.RuneCountInString(a[0].s))), nil
		case List:
			return NumValue(float64(len(a[0].l))), nil
		case Map:
			return NumValue(float64(len(a[0].m))), nil
		}
		return Value{}, kindErr("len", a[0])
	}},
	"min": {1, -1, func(_ Env, a []Value) (Value, error) {
		return pickNum("min", a, func(x, y float64) bool { return x < y })
	}},
	"max": {1, -1, func(_ Env, a []Value) (Value, error) {
		return pickNum("max", a, func(x, y float64) bool { return x > y })
	}},
	"contains": {2, 2, func(_ Env, a []Value) (Value, error) {
		switch a[0].k {
		case List:
			for _, it := range a[0].l {
				if Equal(it, a[1]) {
					return BoolValue(true), nil
				}
			}
			return BoolValue(false), nil
		case Text:
			if a[1].k != Text {
				return Value{}, kindErr("contains", a[1])
			}
			return BoolValue(strings.Contains(a[0].s, a[1].s)), nil
		case Map:
			if a[1].k != Text {
				return Value{}, kindErr("contains", a[1])
			}
			_, ok := a[0].m[a[1].s]
			return BoolValue(ok), nil
		}
		return Value{}, kindErr("contains", a[0])
	}},
	"abs":   {1, 1, num1("abs", math.Abs)},
	"floor": {1, 1, num1("floor", math.Floor)},
	"ceil":  {1, 1, num1("ceil", math.Ceil)},
	"round": {1, 1, num1("round", math.Round)},
	"text": {1, 1, func(_ Env, a []Value) (Value, error) {
		return TextValue(a[0].String()), nil
	}},
	// number(x) is x as a number, an error when it is not one; number(x,
	// fallback) gives fallback instead (v0.3.1), e.g. a button's amount
	// that an older app sent empty: number(event.value, 1).
	"number": {1, 2, func(_ Env, a []Value) (Value, error) {
		n, err := toNumber(a[0])
		if err != nil && len(a) == 2 {
			return a[1], nil
		}
		return n, err
	}},
}

func toNumber(v Value) (Value, error) {
	switch v.k {
	case Num:
		return v, nil
	case Text:
		f, err := strconv.ParseFloat(strings.TrimSpace(v.s), 64)
		if err != nil || math.IsNaN(f) || math.IsInf(f, 0) {
			return Value{}, &Error{Msg: "number(): " + strconv.Quote(v.s) + " is not a number"}
		}
		return NumValue(f), nil
	case Bool:
		if v.b {
			return NumValue(1), nil
		}
		return NumValue(0), nil
	}
	return Value{}, kindErr("number", v)
}

func num1(name string, f func(float64) float64) func(Env, []Value) (Value, error) {
	return func(_ Env, a []Value) (Value, error) {
		if a[0].k != Num {
			return Value{}, kindErr(name, a[0])
		}
		return NumValue(f(a[0].n)), nil
	}
}

func pickNum(name string, a []Value, better func(x, y float64) bool) (Value, error) {
	if len(a) == 1 && a[0].k == List {
		a = a[0].l
		if len(a) == 0 {
			return Value{}, &Error{Msg: name + "() of an empty list"}
		}
	}
	best := 0.0
	for i, v := range a {
		if v.k != Num {
			return Value{}, kindErr(name, v)
		}
		if i == 0 || better(v.n, best) {
			best = v.n
		}
	}
	return NumValue(best), nil
}

func kindErr(fn string, v Value) error {
	return &Error{Msg: fn + "() cannot use a " + v.k.String()}
}

// Eval evaluates e against env.
func (e *Expr) Eval(env Env) (Value, error) {
	return eval(e.root, env)
}

// EvalBool evaluates e and requires a bool.
func (e *Expr) EvalBool(env Env) (bool, error) {
	v, err := e.Eval(env)
	if err != nil {
		return false, err
	}
	if v.k != Bool {
		return false, errorf(e.root.pos, "expected true or false, got a %s", v.k)
	}
	return v.b, nil
}

func eval(n *node, env Env) (Value, error) {
	switch n.op {
	case opConst:
		return n.val, nil
	case opName:
		v, err := env.Lookup(n.path)
		if err != nil {
			return Value{}, at(n.pos, err)
		}
		return v, nil
	case opField:
		x, err := eval(n.kids[0], env)
		if err != nil {
			return Value{}, err
		}
		if x.k != Map {
			return Value{}, errorf(n.pos, "a %s has no field %q", x.k, n.name)
		}
		v, ok := x.m[n.name]
		if !ok {
			return Value{}, errorf(n.pos, "no field %q", n.name)
		}
		return v, nil
	case opIndex:
		x, err := eval(n.kids[0], env)
		if err != nil {
			return Value{}, err
		}
		i, err := eval(n.kids[1], env)
		if err != nil {
			return Value{}, err
		}
		switch x.k {
		case List:
			if i.k != Num || i.n != math.Trunc(i.n) {
				return Value{}, errorf(n.pos, "a list index must be a whole number")
			}
			if i.n < 0 || i.n >= float64(len(x.l)) {
				return Value{}, errorf(n.pos, "index %s is outside the list (%d items)", FormatNum(i.n), len(x.l))
			}
			return x.l[int(i.n)], nil
		case Map:
			if i.k != Text {
				return Value{}, errorf(n.pos, "a map key must be text")
			}
			v, ok := x.m[i.s]
			if !ok {
				return Value{}, errorf(n.pos, "no field %q", i.s)
			}
			return v, nil
		}
		return Value{}, errorf(n.pos, "cannot index a %s", x.k)
	case opCall:
		args := make([]Value, len(n.kids))
		for i, k := range n.kids {
			v, err := eval(k, env)
			if err != nil {
				return Value{}, err
			}
			args[i] = v
		}
		v, err := n.fn.Fn(env, args)
		if err != nil {
			return Value{}, at(n.pos, err)
		}
		return v, nil
	case opList:
		if len(n.kids) > contract.MaxListItems {
			return Value{}, errorf(n.pos, "list has more than %d items", contract.MaxListItems)
		}
		l := make([]Value, len(n.kids))
		for i, k := range n.kids {
			v, err := eval(k, env)
			if err != nil {
				return Value{}, err
			}
			l[i] = v
		}
		return ListValue(l), nil
	case opNeg:
		x, err := eval(n.kids[0], env)
		if err != nil {
			return Value{}, err
		}
		if x.k != Num {
			return Value{}, errorf(n.pos, "cannot negate a %s", x.k)
		}
		return NumValue(-x.n), nil
	case opNot:
		x, err := eval(n.kids[0], env)
		if err != nil {
			return Value{}, err
		}
		if x.k != Bool {
			return Value{}, errorf(n.pos, "not needs true or false, got a %s", x.k)
		}
		return BoolValue(!x.b), nil
	case opAnd, opOr:
		l, err := eval(n.kids[0], env)
		if err != nil {
			return Value{}, err
		}
		if l.k != Bool {
			return Value{}, errorf(n.pos, "%s needs true or false, got a %s", opWord(n.op), l.k)
		}
		if (n.op == opAnd && !l.b) || (n.op == opOr && l.b) {
			return l, nil
		}
		r, err := eval(n.kids[1], env)
		if err != nil {
			return Value{}, err
		}
		if r.k != Bool {
			return Value{}, errorf(n.pos, "%s needs true or false, got a %s", opWord(n.op), r.k)
		}
		return r, nil
	}
	l, err := eval(n.kids[0], env)
	if err != nil {
		return Value{}, err
	}
	r, err := eval(n.kids[1], env)
	if err != nil {
		return Value{}, err
	}
	return binary(n, l, r)
}

func opWord(o op) string {
	if o == opAnd {
		return "and"
	}
	return "or"
}

var opText = map[op]string{opLt: "<", opLe: "<=", opGt: ">", opGe: ">=", opSub: "-", opMul: "*", opDiv: "/", opMod: "%", opAdd: "+"}

func binary(n *node, l, r Value) (Value, error) {
	switch n.op {
	case opEq:
		return BoolValue(Equal(l, r)), nil
	case opNe:
		return BoolValue(!Equal(l, r)), nil
	case opLt, opLe, opGt, opGe:
		var c int
		switch {
		case l.k == Num && r.k == Num:
			c = cmpFloat(l.n, r.n)
		case l.k == Text && r.k == Text:
			c = strings.Compare(l.s, r.s)
		default:
			return Value{}, errorf(n.pos, "cannot compare a %s with a %s", l.k, r.k)
		}
		switch n.op {
		case opLt:
			return BoolValue(c < 0), nil
		case opLe:
			return BoolValue(c <= 0), nil
		case opGt:
			return BoolValue(c > 0), nil
		}
		return BoolValue(c >= 0), nil
	case opAdd:
		switch {
		case l.k == Num && r.k == Num:
			return checkNum(n, l.n+r.n)
		case l.k == List && r.k == List:
			if len(l.l)+len(r.l) > contract.MaxListItems {
				return Value{}, errorf(n.pos, "list would have more than %d items", contract.MaxListItems)
			}
			out := make([]Value, 0, len(l.l)+len(r.l))
			return ListValue(append(append(out, l.l...), r.l...)), nil
		case l.k == Text || r.k == Text:
			if l.k == List || r.k == List || l.k == Map || r.k == Map {
				break
			}
			return TextValue(l.String() + r.String()), nil
		}
	default:
		if l.k == Num && r.k == Num {
			switch n.op {
			case opSub:
				return checkNum(n, l.n-r.n)
			case opMul:
				return checkNum(n, l.n*r.n)
			case opDiv:
				if r.n == 0 {
					return Value{}, errorf(n.pos, "division by zero")
				}
				return checkNum(n, l.n/r.n)
			case opMod:
				if r.n == 0 {
					return Value{}, errorf(n.pos, "division by zero")
				}
				return checkNum(n, math.Mod(l.n, r.n))
			}
		}
	}
	return Value{}, errorf(n.pos, "cannot use %s on a %s and a %s", opText[n.op], l.k, r.k)
}

func cmpFloat(a, b float64) int {
	switch {
	case a < b:
		return -1
	case a > b:
		return 1
	}
	return 0
}

func checkNum(n *node, f float64) (Value, error) {
	if math.IsNaN(f) || math.IsInf(f, 0) {
		return Value{}, errorf(n.pos, "number out of range")
	}
	return NumValue(f), nil
}

// at gives an error without a position the position pos.
func at(pos int, err error) error {
	if e, ok := err.(*Error); ok {
		if e.Pos == 0 {
			return &Error{Pos: pos, Msg: e.Msg}
		}
		return e
	}
	return &Error{Pos: pos, Msg: err.Error()}
}

// ---- templates ----

// MaxTemplateParts caps the {{ }} parts of one template.
const MaxTemplateParts = 16

// Template is text with {{expression}} parts, such as
// "Question {{round}} of 8".
type Template struct {
	src   string
	text  []string // len(exprs)+1 pieces of plain text around the parts
	exprs []*Expr
}

// CompileTemplate parses src.
func CompileTemplate(src string, funcs map[string]*Func) (*Template, error) {
	t := &Template{src: src}
	rest := src
	off := 0
	for {
		i := strings.Index(rest, "{{")
		if i < 0 {
			if j := strings.Index(rest, "}}"); j >= 0 {
				return nil, errorf(off+j, "}} without {{")
			}
			t.text = append(t.text, rest)
			return t, nil
		}
		j := strings.Index(rest[i+2:], "}}")
		if j < 0 {
			return nil, errorf(off+i, "{{ is not closed")
		}
		if len(t.exprs) == MaxTemplateParts {
			return nil, errorf(off+i, "more than %d {{ }} parts", MaxTemplateParts)
		}
		body := rest[i+2 : i+2+j]
		e, err := Compile(body, funcs)
		if err != nil {
			if ee, ok := err.(*Error); ok {
				return nil, &Error{Pos: off + i + 2 + ee.Pos, Msg: ee.Msg}
			}
			return nil, err
		}
		t.text = append(t.text, rest[:i])
		t.exprs = append(t.exprs, e)
		off += i + 2 + j + 2
		rest = rest[i+2+j+2:]
	}
}

// Source returns the template's text.
func (t *Template) Source() string { return t.src }

// Exprs returns the template's expressions.
func (t *Template) Exprs() []*Expr { return t.exprs }

// Render fills in every part.
func (t *Template) Render(env Env) (string, error) {
	if len(t.exprs) == 0 {
		return t.text[0], nil
	}
	var b strings.Builder
	for i, e := range t.exprs {
		b.WriteString(t.text[i])
		v, err := e.Eval(env)
		if err != nil {
			return "", err
		}
		b.WriteString(v.String())
	}
	b.WriteString(t.text[len(t.exprs)])
	return b.String(), nil
}
