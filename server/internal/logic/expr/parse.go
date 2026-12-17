package expr

import (
	"fmt"
	"strconv"
	"strings"
)

// Limits of one expression.
const (
	// MaxParts caps the parts (constants, names, operators, calls) of an
	// expression, which bounds the work of evaluating it.
	MaxParts = 256
	// MaxSource caps an expression's text.
	MaxSource = 2048
	// maxNesting caps brackets inside brackets.
	maxNesting = 32
)

// Error is a compile or evaluation error with the byte offset it refers to.
type Error struct {
	Pos int
	Msg string
}

func (e *Error) Error() string { return fmt.Sprintf("at %d: %s", e.Pos+1, e.Msg) }

func errorf(pos int, format string, args ...any) *Error {
	return &Error{Pos: pos, Msg: fmt.Sprintf(format, args...)}
}

type op uint8

const (
	opConst op = iota
	opName
	opField
	opIndex
	opCall
	opList
	opNeg
	opNot
	opAnd
	opOr
	opEq
	opNe
	opLt
	opLe
	opGt
	opGe
	opAdd
	opSub
	opMul
	opDiv
	opMod
)

type node struct {
	op   op
	pos  int
	val  Value    // opConst
	path []string // opName: a.b.c; opCall: function name parts
	name string   // opField
	fn   *Func    // opCall
	kids []*node
}

// Expr is a compiled expression.
type Expr struct {
	src   string
	root  *node
	names [][]string
	parts int
}

// Source returns the expression's text.
func (e *Expr) Source() string { return e.src }

// Parts returns how many parts the expression has.
func (e *Expr) Parts() int { return e.parts }

// Names returns every name path the expression reads, such as
// ["player", "score"] for player.score, in source order.
func (e *Expr) Names() [][]string { return e.names }

// Const reports whether the expression is a single constant, and its value.
func (e *Expr) Const() (Value, bool) {
	if e.root.op == opConst {
		return e.root.val, true
	}
	return Value{}, false
}

// Constant wraps a value as an expression (for JSON literals in rules).
func Constant(v Value) *Expr {
	return &Expr{src: string(mustJSON(v)), root: &node{op: opConst, val: v}, parts: 1}
}

func mustJSON(v Value) []byte {
	b, err := v.MarshalJSON()
	if err != nil {
		return []byte("null")
	}
	return b
}

// Compile parses src. funcs are the functions it may call (Builtins plus
// any the caller adds); a call to any other name is an error.
func Compile(src string, funcs map[string]*Func) (*Expr, error) {
	if len(src) > MaxSource {
		return nil, errorf(0, "expression is longer than %d characters", MaxSource)
	}
	toks, err := lex(src)
	if err != nil {
		return nil, err
	}
	p := &parser{src: src, toks: toks, funcs: funcs}
	root, err := p.expr()
	if err != nil {
		return nil, err
	}
	if t := p.peek(); t.kind != tEOF {
		return nil, errorf(t.pos, "unexpected %s", t.describe())
	}
	return &Expr{src: src, root: root, names: p.names, parts: p.parts}, nil
}

// ---- lexer ----

type tkind uint8

const (
	tEOF tkind = iota
	tNum
	tStr
	tIdent
	tOp // punctuation and operators, in text
)

type token struct {
	kind tkind
	pos  int
	text string
	num  float64
}

func (t token) describe() string {
	switch t.kind {
	case tEOF:
		return "end of expression"
	case tStr:
		return "text " + strconv.Quote(t.text)
	}
	return strconv.Quote(t.text)
}

func lex(src string) ([]token, error) {
	var toks []token
	i := 0
	for i < len(src) {
		c := src[i]
		switch {
		case c == ' ' || c == '\t' || c == '\n' || c == '\r':
			i++
		case c >= '0' && c <= '9' || (c == '.' && i+1 < len(src) && src[i+1] >= '0' && src[i+1] <= '9'):
			j := i
			for j < len(src) && (src[j] >= '0' && src[j] <= '9' || src[j] == '.') {
				j++
			}
			if j < len(src) && (src[j] == 'e' || src[j] == 'E') {
				k := j + 1
				if k < len(src) && (src[k] == '+' || src[k] == '-') {
					k++
				}
				if k < len(src) && src[k] >= '0' && src[k] <= '9' {
					j = k
					for j < len(src) && src[j] >= '0' && src[j] <= '9' {
						j++
					}
				}
			}
			f, err := strconv.ParseFloat(src[i:j], 64)
			if err != nil {
				return nil, errorf(i, "bad number %q", src[i:j])
			}
			toks = append(toks, token{kind: tNum, pos: i, text: src[i:j], num: f})
			i = j
		case c == '\'' || c == '"':
			var b strings.Builder
			j := i + 1
			closed := false
			for j < len(src) {
				d := src[j]
				if d == c {
					closed = true
					j++
					break
				}
				if d == '\\' && j+1 < len(src) {
					switch e := src[j+1]; e {
					case 'n':
						b.WriteByte('\n')
					case 't':
						b.WriteByte('\t')
					case '\\', '\'', '"':
						b.WriteByte(e)
					default:
						return nil, errorf(j, "unknown escape \\%c", e)
					}
					j += 2
					continue
				}
				b.WriteByte(d)
				j++
			}
			if !closed {
				return nil, errorf(i, "text is not closed")
			}
			toks = append(toks, token{kind: tStr, pos: i, text: b.String()})
			i = j
		case c == '_' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z':
			j := i + 1
			for j < len(src) && (src[j] == '_' || src[j] >= 'a' && src[j] <= 'z' || src[j] >= 'A' && src[j] <= 'Z' || src[j] >= '0' && src[j] <= '9') {
				j++
			}
			toks = append(toks, token{kind: tIdent, pos: i, text: src[i:j]})
			i = j
		default:
			two := ""
			if i+1 < len(src) {
				two = src[i : i+2]
			}
			switch two {
			case "==", "!=", "<=", ">=":
				toks = append(toks, token{kind: tOp, pos: i, text: two})
				i += 2
				continue
			}
			switch c {
			case '(', ')', '[', ']', ',', '.', '+', '-', '*', '/', '%', '<', '>':
				toks = append(toks, token{kind: tOp, pos: i, text: string(c)})
				i++
			case '=':
				return nil, errorf(i, "use == to compare")
			case '&', '|', '!':
				return nil, errorf(i, "use and, or, not")
			default:
				return nil, errorf(i, "unexpected character %q", c)
			}
		}
	}
	toks = append(toks, token{kind: tEOF, pos: len(src)})
	return toks, nil
}

// ---- parser ----

type parser struct {
	src    string
	toks   []token
	i      int
	funcs  map[string]*Func
	names  [][]string
	parts  int
	nested int
}

func (p *parser) peek() token { return p.toks[p.i] }
func (p *parser) next() token {
	t := p.toks[p.i]
	if t.kind != tEOF {
		p.i++
	}
	return t
}

func (p *parser) isOp(text string) bool {
	t := p.peek()
	return t.kind == tOp && t.text == text
}

func (p *parser) isWord(text string) bool {
	t := p.peek()
	return t.kind == tIdent && t.text == text
}

func (p *parser) mk(o op, pos int, kids ...*node) (*node, error) {
	p.parts++
	if p.parts > MaxParts {
		return nil, errorf(pos, "expression has more than %d parts", MaxParts)
	}
	return &node{op: o, pos: pos, kids: kids}, nil
}

func (p *parser) expect(text string) error {
	t := p.next()
	if t.kind != tOp || t.text != text {
		return errorf(t.pos, "expected %q, found %s", text, t.describe())
	}
	return nil
}

func (p *parser) expr() (*node, error) { return p.or() }

func (p *parser) or() (*node, error) {
	l, err := p.and()
	if err != nil {
		return nil, err
	}
	for p.isWord("or") {
		pos := p.next().pos
		r, err := p.and()
		if err != nil {
			return nil, err
		}
		if l, err = p.mk(opOr, pos, l, r); err != nil {
			return nil, err
		}
	}
	return l, nil
}

func (p *parser) and() (*node, error) {
	l, err := p.not()
	if err != nil {
		return nil, err
	}
	for p.isWord("and") {
		pos := p.next().pos
		r, err := p.not()
		if err != nil {
			return nil, err
		}
		if l, err = p.mk(opAnd, pos, l, r); err != nil {
			return nil, err
		}
	}
	return l, nil
}

func (p *parser) not() (*node, error) {
	if p.isWord("not") {
		pos := p.next().pos
		if err := p.enter(pos); err != nil {
			return nil, err
		}
		x, err := p.not()
		p.nested--
		if err != nil {
			return nil, err
		}
		return p.mk(opNot, pos, x)
	}
	return p.cmp()
}

var cmpOps = map[string]op{"==": opEq, "!=": opNe, "<": opLt, "<=": opLe, ">": opGt, ">=": opGe}

func (p *parser) cmp() (*node, error) {
	l, err := p.add()
	if err != nil {
		return nil, err
	}
	if t := p.peek(); t.kind == tOp {
		if o, ok := cmpOps[t.text]; ok {
			p.next()
			r, err := p.add()
			if err != nil {
				return nil, err
			}
			if t2 := p.peek(); t2.kind == tOp {
				if _, again := cmpOps[t2.text]; again {
					return nil, errorf(t2.pos, "comparisons cannot be chained; join them with and")
				}
			}
			return p.mk(o, t.pos, l, r)
		}
	}
	return l, nil
}

func (p *parser) add() (*node, error) {
	l, err := p.mul()
	if err != nil {
		return nil, err
	}
	for p.isOp("+") || p.isOp("-") {
		t := p.next()
		r, err := p.mul()
		if err != nil {
			return nil, err
		}
		o := opAdd
		if t.text == "-" {
			o = opSub
		}
		if l, err = p.mk(o, t.pos, l, r); err != nil {
			return nil, err
		}
	}
	return l, nil
}

func (p *parser) mul() (*node, error) {
	l, err := p.unary()
	if err != nil {
		return nil, err
	}
	for p.isOp("*") || p.isOp("/") || p.isOp("%") {
		t := p.next()
		r, err := p.unary()
		if err != nil {
			return nil, err
		}
		o := map[string]op{"*": opMul, "/": opDiv, "%": opMod}[t.text]
		if l, err = p.mk(o, t.pos, l, r); err != nil {
			return nil, err
		}
	}
	return l, nil
}

func (p *parser) unary() (*node, error) {
	if p.isOp("-") {
		pos := p.next().pos
		if err := p.enter(pos); err != nil {
			return nil, err
		}
		x, err := p.unary()
		p.nested--
		if err != nil {
			return nil, err
		}
		if x.op == opConst && x.val.k == Num { // fold -5
			x.val.n = -x.val.n
			x.pos = pos
			return x, nil
		}
		return p.mk(opNeg, pos, x)
	}
	return p.postfix()
}

func (p *parser) enter(pos int) error {
	p.nested++
	if p.nested > maxNesting {
		return errorf(pos, "nested deeper than %d", maxNesting)
	}
	return nil
}

func (p *parser) postfix() (*node, error) {
	x, err := p.primary()
	if err != nil {
		return nil, err
	}
	for {
		switch {
		case p.isOp("["):
			pos := p.next().pos
			if err := p.enter(pos); err != nil {
				return nil, err
			}
			idx, err := p.expr()
			p.nested--
			if err != nil {
				return nil, err
			}
			if err := p.expect("]"); err != nil {
				return nil, err
			}
			if x, err = p.mk(opIndex, pos, x, idx); err != nil {
				return nil, err
			}
		case p.isOp("."):
			pos := p.next().pos
			t := p.next()
			if t.kind != tIdent {
				return nil, errorf(t.pos, "expected a name after '.', found %s", t.describe())
			}
			if x, err = p.mk(opField, pos, x); err != nil {
				return nil, err
			}
			x.name = t.text
		default:
			return x, nil
		}
	}
}

var keywords = map[string]bool{"and": true, "or": true, "not": true, "true": true, "false": true, "null": true}

func (p *parser) primary() (*node, error) {
	t := p.next()
	switch t.kind {
	case tNum:
		n, err := p.mk(opConst, t.pos)
		if err != nil {
			return nil, err
		}
		n.val = NumValue(t.num)
		return n, nil
	case tStr:
		n, err := p.mk(opConst, t.pos)
		if err != nil {
			return nil, err
		}
		n.val = TextValue(t.text)
		return n, nil
	case tIdent:
		switch t.text {
		case "true", "false":
			n, err := p.mk(opConst, t.pos)
			if err != nil {
				return nil, err
			}
			n.val = BoolValue(t.text == "true")
			return n, nil
		case "null":
			return p.mk(opConst, t.pos)
		case "and", "or", "not":
			return nil, errorf(t.pos, "unexpected %q", t.text)
		}
		// A name path a.b.c, or a call a.b(...).
		path := []string{t.text}
		for p.isOp(".") && p.toks[p.i+1].kind == tIdent && !keywords[p.toks[p.i+1].text] {
			p.next()
			path = append(path, p.next().text)
		}
		if p.isOp("(") {
			return p.call(t.pos, path)
		}
		n, err := p.mk(opName, t.pos)
		if err != nil {
			return nil, err
		}
		n.path = path
		p.names = append(p.names, path)
		return n, nil
	case tOp:
		switch t.text {
		case "(":
			if err := p.enter(t.pos); err != nil {
				return nil, err
			}
			x, err := p.expr()
			p.nested--
			if err != nil {
				return nil, err
			}
			if err := p.expect(")"); err != nil {
				return nil, err
			}
			return x, nil
		case "[":
			if err := p.enter(t.pos); err != nil {
				return nil, err
			}
			defer func() { p.nested-- }()
			n, err := p.mk(opList, t.pos)
			if err != nil {
				return nil, err
			}
			for !p.isOp("]") {
				it, err := p.expr()
				if err != nil {
					return nil, err
				}
				n.kids = append(n.kids, it)
				if !p.isOp(",") {
					break
				}
				p.next()
			}
			if err := p.expect("]"); err != nil {
				return nil, err
			}
			return n, nil
		}
	}
	return nil, errorf(t.pos, "unexpected %s", t.describe())
}

func (p *parser) call(pos int, path []string) (*node, error) {
	name := strings.Join(path, ".")
	fn := p.funcs[name]
	if fn == nil {
		return nil, errorf(pos, "unknown function %s()", name)
	}
	p.next() // (
	if err := p.enter(pos); err != nil {
		return nil, err
	}
	defer func() { p.nested-- }()
	n, err := p.mk(opCall, pos)
	if err != nil {
		return nil, err
	}
	n.path = path
	n.fn = fn
	for !p.isOp(")") {
		a, err := p.expr()
		if err != nil {
			return nil, err
		}
		n.kids = append(n.kids, a)
		if !p.isOp(",") {
			break
		}
		p.next()
	}
	if err := p.expect(")"); err != nil {
		return nil, err
	}
	if len(n.kids) < fn.Min || (fn.Max >= 0 && len(n.kids) > fn.Max) {
		return nil, errorf(pos, "%s() takes %s", name, fn.arity())
	}
	return n, nil
}
