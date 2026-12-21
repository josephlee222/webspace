// Package pyjson reads and writes JSON the way Python does. The sample
// generators (tools/gltfgen) write voxel sources in Python and wsd's builder
// (internal/voxbuild) reads them and writes spaces, so both keep one format
// and a build is the same bytes on every machine.
//
// The formatting rules:
//
//   - Numbers keep what they were: a JSON number without a fraction or an
//     exponent is an Int, any other is a Float (Python's json.loads), and
//     an Int is written back as a whole number.
//   - A Float is written as Python's repr: the shortest text that reads
//     back to the same float64, in plain notation from 1e-4 up to 1e16 and
//     with an exponent of at least two digits outside it ("1e-05").
//   - Objects keep their key order (Python dicts); a key set twice keeps
//     its first place and its last value.
//   - Text is written with Python's ensure_ascii: every character outside
//     printable ASCII as \uXXXX in lower-case hex (pairs past U+FFFF).
//   - Compact is json.dumps(v, separators=(",", ":")); Indent is
//     json.dumps(v, indent=n) (items end with ",", keys with ": ").
//
// R rounds like the kit's r(): Python's round(x, 5) (correctly rounded, ties
// to even), an Int stays an Int, and zero of either kind is 0.0.
package pyjson

import (
	"errors"
	"fmt"
	"math"
	"strconv"
	"strings"
	"unicode/utf16"
	"unicode/utf8"
)

// Int is a JSON whole number (Python int).
type Int int64

// Float is a JSON number with a fraction or an exponent (Python float).
type Float float64

// Object is a JSON object with its keys in order (Python dict).
type Object struct {
	keys []string
	vals map[string]any
}

// NewObject makes an empty object. Pairs (key, value, key, value...) are
// set in order.
func NewObject(pairs ...any) *Object {
	o := &Object{vals: map[string]any{}}
	for i := 0; i+1 < len(pairs); i += 2 {
		o.Set(pairs[i].(string), pairs[i+1])
	}
	return o
}

// Set stores a value; a new key goes last, a known one keeps its place.
func (o *Object) Set(key string, v any) {
	if o.vals == nil {
		o.vals = map[string]any{}
	}
	if _, ok := o.vals[key]; !ok {
		o.keys = append(o.keys, key)
	}
	o.vals[key] = v
}

// Get returns a value and whether the key is there.
func (o *Object) Get(key string) (any, bool) {
	if o == nil {
		return nil, false
	}
	v, ok := o.vals[key]
	return v, ok
}

// Has says whether the key is there.
func (o *Object) Has(key string) bool {
	_, ok := o.Get(key)
	return ok
}

// Keys returns the keys in order (do not change the slice).
func (o *Object) Keys() []string {
	if o == nil {
		return nil
	}
	return o.keys
}

// Len is the number of keys.
func (o *Object) Len() int {
	if o == nil {
		return 0
	}
	return len(o.keys)
}

// Delete removes a key.
func (o *Object) Delete(key string) {
	if !o.Has(key) {
		return
	}
	delete(o.vals, key)
	for i, k := range o.keys {
		if k == key {
			o.keys = append(o.keys[:i:i], o.keys[i+1:]...)
			break
		}
	}
}

// Copy is a shallow copy (Python dict(o)).
func (o *Object) Copy() *Object {
	c := NewObject()
	for _, k := range o.Keys() {
		c.Set(k, o.vals[k])
	}
	return c
}

// ---------------------------------------------------------------------------
// Numbers
// ---------------------------------------------------------------------------

// Repr is Python's repr of a float.
func Repr(f float64) string {
	switch {
	case math.IsNaN(f):
		return "nan"
	case math.IsInf(f, 1):
		return "inf"
	case math.IsInf(f, -1):
		return "-inf"
	case f == 0:
		if math.Signbit(f) {
			return "-0.0"
		}
		return "0.0"
	}
	sign := ""
	if f < 0 {
		sign, f = "-", -f
	}
	e := strconv.FormatFloat(f, 'e', -1, 64) // d.ddddde±XX
	mant, exp, _ := strings.Cut(e, "e")
	digits := strings.Replace(mant, ".", "", 1)
	x, _ := strconv.Atoi(exp)
	decpt := x + 1 // value = 0.digits * 10^decpt
	if decpt > -4 && decpt <= 16 {
		switch {
		case decpt <= 0:
			return sign + "0." + strings.Repeat("0", -decpt) + digits
		case decpt >= len(digits):
			return sign + digits + strings.Repeat("0", decpt-len(digits)) + ".0"
		default:
			return sign + digits[:decpt] + "." + digits[decpt:]
		}
	}
	out := sign + digits[:1]
	if len(digits) > 1 {
		out += "." + digits[1:]
	}
	x = decpt - 1
	es := "+"
	if x < 0 {
		es, x = "-", -x
	}
	return fmt.Sprintf("%se%s%02d", out, es, x)
}

// Round is Python's round(x, nd) for a float: the decimal nearest to x's
// exact value, ties to even, read back as a float64.
func Round(x float64, nd int) float64 {
	if math.IsNaN(x) || math.IsInf(x, 0) {
		return x
	}
	v, _ := strconv.ParseFloat(strconv.FormatFloat(x, 'f', nd, 64), 64)
	return v
}

// RoundHalfEven is Python's round(x) (no digits): the nearest whole
// number, ties to even.
func RoundHalfEven(x float64) int {
	return int(math.RoundToEven(x))
}

// R rounds: round to 5 places; an Int stays an Int; zero is 0.0.
func R(v any) any {
	switch n := v.(type) {
	case Int:
		if n == 0 {
			return Float(0)
		}
		return n
	case Float:
		return Float(RF(float64(n)))
	case float64:
		return Float(RF(n))
	case int:
		if n == 0 {
			return Float(0)
		}
		return Int(n)
	case bool: // Python's bool is an int
		if n {
			return Int(1)
		}
		return Float(0)
	}
	panic(fmt.Sprintf("pyjson.R: %T is not a number", v))
}

// RF is R for a float64: round(x, 5), without -0.0.
func RF(x float64) float64 {
	v := Round(x, 5)
	if v == 0 {
		return 0
	}
	return v
}

// Number reads an Int or a Float as a float64 (Python float(v)); ok is
// false for anything else (bools included).
func Number(v any) (float64, bool) {
	switch n := v.(type) {
	case Int:
		return float64(n), true
	case Float:
		return float64(n), true
	}
	return 0, false
}

// Truthy is Python's bool(v) for JSON values.
func Truthy(v any) bool {
	switch x := v.(type) {
	case nil:
		return false
	case bool:
		return x
	case Int:
		return x != 0
	case Float:
		return x != 0
	case string:
		return x != ""
	case []any:
		return len(x) > 0
	case *Object:
		return x.Len() > 0
	}
	return true
}

// Equal is Python's == for JSON values (1 == 1.0, key order ignored).
func Equal(a, b any) bool {
	if fa, ok := Number(a); ok {
		fb, ok := Number(b)
		return ok && fa == fb
	}
	switch x := a.(type) {
	case nil:
		return b == nil
	case bool:
		y, ok := b.(bool)
		return ok && x == y
	case string:
		y, ok := b.(string)
		return ok && x == y
	case []any:
		y, ok := b.([]any)
		if !ok || len(x) != len(y) {
			return false
		}
		for i := range x {
			if !Equal(x[i], y[i]) {
				return false
			}
		}
		return true
	case *Object:
		y, ok := b.(*Object)
		if !ok || x.Len() != y.Len() {
			return false
		}
		for _, k := range x.keys {
			w, ok := y.Get(k)
			if !ok || !Equal(x.vals[k], w) {
				return false
			}
		}
		return true
	}
	return false
}

// ---------------------------------------------------------------------------
// Reading
// ---------------------------------------------------------------------------

// Parse reads one JSON document (Python's json.loads, which also takes
// NaN, Infinity and -Infinity).
func Parse(data []byte) (any, error) {
	p := &parser{b: data}
	p.space()
	v, err := p.value(0)
	if err != nil {
		return nil, err
	}
	p.space()
	if p.i != len(p.b) {
		return nil, p.fail("Extra data")
	}
	return v, nil
}

type parser struct {
	b []byte
	i int
}

const maxDepth = 512

func (p *parser) fail(msg string) error {
	line, col := 1, 1
	for _, c := range p.b[:min(p.i, len(p.b))] {
		if c == '\n' {
			line, col = line+1, 1
		} else {
			col++
		}
	}
	return fmt.Errorf("%s: line %d column %d (char %d)", msg, line, col, p.i)
}

func (p *parser) space() {
	for p.i < len(p.b) {
		switch p.b[p.i] {
		case ' ', '\t', '\n', '\r':
			p.i++
		default:
			return
		}
	}
}

func (p *parser) lit(s string) bool {
	if strings.HasPrefix(string(p.b[p.i:min(len(p.b), p.i+len(s))]), s) {
		p.i += len(s)
		return true
	}
	return false
}

func (p *parser) value(depth int) (any, error) {
	if depth > maxDepth {
		return nil, p.fail("Too deeply nested")
	}
	if p.i >= len(p.b) {
		return nil, p.fail("Expecting value")
	}
	switch c := p.b[p.i]; {
	case c == '{':
		return p.object(depth)
	case c == '[':
		return p.array(depth)
	case c == '"':
		return p.str()
	case p.lit("true"):
		return true, nil
	case p.lit("false"):
		return false, nil
	case p.lit("null"):
		return nil, nil
	case p.lit("NaN"):
		return Float(math.NaN()), nil
	case p.lit("Infinity"):
		return Float(math.Inf(1)), nil
	case p.lit("-Infinity"):
		return Float(math.Inf(-1)), nil
	case c == '-' || (c >= '0' && c <= '9'):
		return p.number()
	}
	return nil, p.fail("Expecting value")
}

func (p *parser) number() (any, error) {
	start := p.i
	if p.b[p.i] == '-' {
		p.i++
	}
	digits := func() int {
		n := 0
		for p.i < len(p.b) && p.b[p.i] >= '0' && p.b[p.i] <= '9' {
			p.i++
			n++
		}
		return n
	}
	if p.i < len(p.b) && p.b[p.i] == '0' {
		p.i++
	} else if digits() == 0 {
		p.i = start
		return nil, p.fail("Expecting value")
	}
	isFloat := false
	if p.i+1 < len(p.b) && p.b[p.i] == '.' && p.b[p.i+1] >= '0' && p.b[p.i+1] <= '9' {
		p.i++
		digits()
		isFloat = true
	}
	if p.i < len(p.b) && (p.b[p.i] == 'e' || p.b[p.i] == 'E') {
		save := p.i
		p.i++
		if p.i < len(p.b) && (p.b[p.i] == '+' || p.b[p.i] == '-') {
			p.i++
		}
		if digits() == 0 {
			p.i = save
		} else {
			isFloat = true
		}
	}
	text := string(p.b[start:p.i])
	if !isFloat {
		n, err := strconv.ParseInt(text, 10, 64)
		if err != nil {
			return nil, p.fail("Number too big")
		}
		return Int(n), nil
	}
	f, err := strconv.ParseFloat(text, 64)
	if err != nil && !errors.Is(err, strconv.ErrRange) {
		return nil, p.fail("Bad number")
	}
	return Float(f), nil
}

func (p *parser) str() (string, error) {
	p.i++ // "
	var sb strings.Builder
	for {
		if p.i >= len(p.b) {
			return "", p.fail("Unterminated string starting at")
		}
		c := p.b[p.i]
		switch {
		case c == '"':
			p.i++
			return sb.String(), nil
		case c == '\\':
			if p.i+1 >= len(p.b) {
				return "", p.fail("Unterminated string starting at")
			}
			e := p.b[p.i+1]
			p.i += 2
			switch e {
			case '"', '\\', '/':
				sb.WriteByte(e)
			case 'b':
				sb.WriteByte('\b')
			case 'f':
				sb.WriteByte('\f')
			case 'n':
				sb.WriteByte('\n')
			case 'r':
				sb.WriteByte('\r')
			case 't':
				sb.WriteByte('\t')
			case 'u':
				r, ok := p.hex4()
				if !ok {
					return "", p.fail("Invalid \\uXXXX escape")
				}
				if utf16.IsSurrogate(r) && r < 0xdc00 && p.i+1 < len(p.b) && p.b[p.i] == '\\' && p.b[p.i+1] == 'u' {
					save := p.i
					p.i += 2
					if r2, ok := p.hex4(); ok && r2 >= 0xdc00 && r2 <= 0xdfff {
						r = utf16.DecodeRune(r, r2)
					} else {
						p.i = save
					}
				}
				sb.WriteRune(r) // a lone surrogate becomes U+FFFD
			default:
				p.i -= 2
				return "", p.fail("Invalid \\escape")
			}
		case c < 0x20:
			return "", p.fail("Invalid control character at")
		default:
			r, n := utf8.DecodeRune(p.b[p.i:])
			sb.WriteRune(r)
			p.i += n
		}
	}
}

func (p *parser) hex4() (rune, bool) {
	if p.i+4 > len(p.b) {
		return 0, false
	}
	n, err := strconv.ParseUint(string(p.b[p.i:p.i+4]), 16, 32)
	if err != nil {
		return 0, false
	}
	p.i += 4
	return rune(n), true
}

func (p *parser) array(depth int) ([]any, error) {
	p.i++
	out := []any{}
	p.space()
	if p.i < len(p.b) && p.b[p.i] == ']' {
		p.i++
		return out, nil
	}
	for {
		p.space()
		v, err := p.value(depth + 1)
		if err != nil {
			return nil, err
		}
		out = append(out, v)
		p.space()
		if p.i >= len(p.b) {
			return nil, p.fail("Expecting ',' delimiter")
		}
		switch p.b[p.i] {
		case ',':
			p.i++
		case ']':
			p.i++
			return out, nil
		default:
			return nil, p.fail("Expecting ',' delimiter")
		}
	}
}

func (p *parser) object(depth int) (*Object, error) {
	p.i++
	o := NewObject()
	p.space()
	if p.i < len(p.b) && p.b[p.i] == '}' {
		p.i++
		return o, nil
	}
	for {
		p.space()
		if p.i >= len(p.b) || p.b[p.i] != '"' {
			return nil, p.fail("Expecting property name enclosed in double quotes")
		}
		k, err := p.str()
		if err != nil {
			return nil, err
		}
		p.space()
		if p.i >= len(p.b) || p.b[p.i] != ':' {
			return nil, p.fail("Expecting ':' delimiter")
		}
		p.i++
		p.space()
		v, err := p.value(depth + 1)
		if err != nil {
			return nil, err
		}
		o.Set(k, v)
		p.space()
		if p.i >= len(p.b) {
			return nil, p.fail("Expecting ',' delimiter")
		}
		switch p.b[p.i] {
		case ',':
			p.i++
		case '}':
			p.i++
			return o, nil
		default:
			return nil, p.fail("Expecting ',' delimiter")
		}
	}
}

// ---------------------------------------------------------------------------
// Writing
// ---------------------------------------------------------------------------

// Compact is json.dumps(v, separators=(",", ":")).
func Compact(v any) []byte {
	var sb strings.Builder
	writer{indent: -1}.write(&sb, v, 0)
	return []byte(sb.String())
}

// Dumps is json.dumps(v): one line, with Python's default separators
// (", " and ": ").
func Dumps(v any) []byte {
	var sb strings.Builder
	writer{indent: -1, spaced: true}.write(&sb, v, 0)
	return []byte(sb.String())
}

// Indent is json.dumps(v, indent=n).
func Indent(v any, n int) []byte {
	var sb strings.Builder
	writer{indent: n}.write(&sb, v, 0)
	return []byte(sb.String())
}

// writer holds json.dumps's layout: indent < 0 writes one line, spaced
// puts a space after "," on that line (": " always comes with indent or
// spaced).
type writer struct {
	indent int
	spaced bool
}

// newline starts a line at depth l when indenting.
func (w writer) newline(sb *strings.Builder, l int) {
	if w.indent >= 0 {
		sb.WriteByte('\n')
		sb.WriteString(strings.Repeat(" ", w.indent*l))
	}
}

// sep is the space after "," on one spaced line.
func (w writer) sep(sb *strings.Builder) {
	if w.indent < 0 && w.spaced {
		sb.WriteByte(' ')
	}
}

func (w writer) write(sb *strings.Builder, v any, level int) {
	switch x := v.(type) {
	case nil:
		sb.WriteString("null")
	case bool:
		if x {
			sb.WriteString("true")
		} else {
			sb.WriteString("false")
		}
	case Int:
		sb.WriteString(strconv.FormatInt(int64(x), 10))
	case int:
		sb.WriteString(strconv.Itoa(x))
	case Float:
		writeFloat(sb, float64(x))
	case float64:
		writeFloat(sb, x)
	case string:
		Quote(sb, x)
	case []any:
		if len(x) == 0 {
			sb.WriteString("[]")
			return
		}
		sb.WriteByte('[')
		for i, e := range x {
			if i > 0 {
				sb.WriteByte(',')
				w.sep(sb)
			}
			w.newline(sb, level+1)
			w.write(sb, e, level+1)
		}
		w.newline(sb, level)
		sb.WriteByte(']')
	case *Object:
		if x.Len() == 0 {
			sb.WriteString("{}")
			return
		}
		sb.WriteByte('{')
		for i, k := range x.keys {
			if i > 0 {
				sb.WriteByte(',')
				w.sep(sb)
			}
			w.newline(sb, level+1)
			Quote(sb, k)
			sb.WriteByte(':')
			if w.indent >= 0 || w.spaced {
				sb.WriteByte(' ')
			}
			w.write(sb, x.vals[k], level+1)
		}
		w.newline(sb, level)
		sb.WriteByte('}')
	default:
		panic(fmt.Sprintf("pyjson: cannot write %T", v))
	}
}

func writeFloat(sb *strings.Builder, f float64) {
	switch {
	case math.IsNaN(f):
		sb.WriteString("NaN")
	case math.IsInf(f, 1):
		sb.WriteString("Infinity")
	case math.IsInf(f, -1):
		sb.WriteString("-Infinity")
	default:
		sb.WriteString(Repr(f))
	}
}

// Quote writes s as a JSON string with Python's ensure_ascii escapes.
func Quote(sb *strings.Builder, s string) {
	const hexdigits = "0123456789abcdef"
	u4 := func(r rune) {
		sb.WriteString(`\u`)
		for sh := 12; sh >= 0; sh -= 4 {
			sb.WriteByte(hexdigits[(r>>sh)&15])
		}
	}
	sb.WriteByte('"')
	for _, r := range s {
		switch {
		case r == '"':
			sb.WriteString(`\"`)
		case r == '\\':
			sb.WriteString(`\\`)
		case r == '\n':
			sb.WriteString(`\n`)
		case r == '\r':
			sb.WriteString(`\r`)
		case r == '\t':
			sb.WriteString(`\t`)
		case r == '\b':
			sb.WriteString(`\b`)
		case r == '\f':
			sb.WriteString(`\f`)
		case r >= ' ' && r <= '~':
			sb.WriteRune(r)
		case r > 0xffff:
			a, b := utf16.EncodeRune(r)
			u4(a)
			u4(b)
		default:
			u4(r)
		}
	}
	sb.WriteByte('"')
}

// ReprValue is Python's repr of a JSON value, for messages that quote one
// ({value!r}).
func ReprValue(v any) string {
	switch x := v.(type) {
	case nil:
		return "None"
	case bool:
		if x {
			return "True"
		}
		return "False"
	case Int:
		return strconv.FormatInt(int64(x), 10)
	case int:
		return strconv.Itoa(x)
	case Float:
		return Repr(float64(x))
	case float64:
		return Repr(x)
	case string:
		return ReprString(x)
	case []any:
		parts := make([]string, len(x))
		for i, e := range x {
			parts[i] = ReprValue(e)
		}
		return "[" + strings.Join(parts, ", ") + "]"
	case *Object:
		parts := make([]string, 0, x.Len())
		for _, k := range x.keys {
			parts = append(parts, ReprString(k)+": "+ReprValue(x.vals[k]))
		}
		return "{" + strings.Join(parts, ", ") + "}"
	}
	return fmt.Sprint(v)
}

// ReprString is Python's repr of a str.
func ReprString(s string) string {
	q := byte('\'')
	if strings.ContainsRune(s, '\'') && !strings.ContainsRune(s, '"') {
		q = '"'
	}
	var sb strings.Builder
	sb.WriteByte(q)
	for _, r := range s {
		switch {
		case r == rune(q) || r == '\\':
			sb.WriteByte('\\')
			sb.WriteRune(r)
		case r == '\n':
			sb.WriteString(`\n`)
		case r == '\r':
			sb.WriteString(`\r`)
		case r == '\t':
			sb.WriteString(`\t`)
		case r < 0x20 || r == 0x7f:
			fmt.Fprintf(&sb, `\x%02x`, r)
		default:
			sb.WriteRune(r)
		}
	}
	sb.WriteByte(q)
	return sb.String()
}

// ReprG is Python's format(f, "g"): six significant digits, no trailing
// zeros, an exponent below 1e-4 and from 1e6.
func ReprG(f float64) string {
	return strconv.FormatFloat(f, 'g', 6, 64)
}
