// Package expr is the expression language of space logic: conditions such as
// `state.quiz == 'asking' and player.answer == ”` and values such as
// `player.score + 500`.
//
// It has values (null, bool, number, text, list, map), operators, names,
// indexing and calls to a fixed set of functions, and nothing else: no
// loops, no assignments, no user functions. An expression has at most
// MaxParts parts, so evaluating one is bounded work.
package expr

import (
	"encoding/json"
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"
)

// Kind is a value's type.
type Kind uint8

// Value kinds. Lists and maps are read-only once made: operations that
// change one build a new value.
const (
	Null Kind = iota
	Bool
	Num
	Text
	List
	Map
)

var kindNames = [...]string{"null", "bool", "number", "text", "list", "map"}

func (k Kind) String() string {
	if int(k) < len(kindNames) {
		return kindNames[k]
	}
	return "kind(" + strconv.Itoa(int(k)) + ")"
}

// Value is one expression value. The zero Value is null.
type Value struct {
	k Kind
	b bool
	n float64
	s string
	l []Value
	m map[string]Value
}

// Constructors.
func NullValue() Value                        { return Value{} }
func BoolValue(b bool) Value                  { return Value{k: Bool, b: b} }
func NumValue(n float64) Value                { return Value{k: Num, n: n} }
func TextValue(s string) Value                { return Value{k: Text, s: s} }
func ListValue(l []Value) Value               { return Value{k: List, l: l} }
func MapValue(m map[string]Value) Value       { return Value{k: Map, m: m} }
func (v Value) Kind() Kind                    { return v.k }
func (v Value) IsNull() bool                  { return v.k == Null }
func (v Value) Bool() (bool, bool)            { return v.b, v.k == Bool }
func (v Value) Num() (float64, bool)          { return v.n, v.k == Num }
func (v Value) Text() (string, bool)          { return v.s, v.k == Text }
func (v Value) List() ([]Value, bool)         { return v.l, v.k == List }
func (v Value) Map() (map[string]Value, bool) { return v.m, v.k == Map }

// Equal reports whether a and b are the same value. Lists and maps compare
// item by item; values of different kinds are never equal.
func Equal(a, b Value) bool {
	if a.k != b.k {
		return false
	}
	switch a.k {
	case Null:
		return true
	case Bool:
		return a.b == b.b
	case Num:
		return a.n == b.n
	case Text:
		return a.s == b.s
	case List:
		if len(a.l) != len(b.l) {
			return false
		}
		for i := range a.l {
			if !Equal(a.l[i], b.l[i]) {
				return false
			}
		}
		return true
	case Map:
		if len(a.m) != len(b.m) {
			return false
		}
		for k, av := range a.m {
			bv, ok := b.m[k]
			if !ok || !Equal(av, bv) {
				return false
			}
		}
		return true
	}
	return false
}

// String formats v the way templates show it: whole numbers without a
// decimal point, text as is, lists as "a, b, c".
func (v Value) String() string {
	switch v.k {
	case Null:
		return ""
	case Bool:
		if v.b {
			return "true"
		}
		return "false"
	case Num:
		return FormatNum(v.n)
	case Text:
		return v.s
	case List:
		parts := make([]string, len(v.l))
		for i, it := range v.l {
			parts[i] = it.String()
		}
		return strings.Join(parts, ", ")
	case Map:
		b, _ := json.Marshal(v)
		return string(b)
	}
	return ""
}

// FormatNum prints whole numbers without ".0" and others in the shortest
// form that reads back the same.
func FormatNum(n float64) string {
	if n == math.Trunc(n) && math.Abs(n) < 1e15 {
		return strconv.FormatInt(int64(n), 10)
	}
	return strconv.FormatFloat(n, 'g', -1, 64)
}

// Size is the value's weight for the variable budget: 8 bytes for a scalar,
// the text's bytes, and the sum of a list's or map's items.
func (v Value) Size() int {
	switch v.k {
	case Text:
		return 8 + len(v.s)
	case List:
		n := 8
		for _, it := range v.l {
			n += it.Size()
		}
		return n
	case Map:
		n := 8
		for k, it := range v.m {
			n += len(k) + it.Size()
		}
		return n
	}
	return 8
}

// MarshalJSON writes v as plain JSON (maps with sorted keys).
func (v Value) MarshalJSON() ([]byte, error) {
	switch v.k {
	case Null:
		return []byte("null"), nil
	case Bool:
		return json.Marshal(v.b)
	case Num:
		if math.IsNaN(v.n) || math.IsInf(v.n, 0) {
			return []byte("null"), nil
		}
		return []byte(FormatNum(v.n)), nil
	case Text:
		return json.Marshal(v.s)
	case List:
		if v.l == nil {
			return []byte("[]"), nil
		}
		return json.Marshal(v.l)
	case Map:
		keys := make([]string, 0, len(v.m))
		for k := range v.m {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		var b strings.Builder
		b.WriteByte('{')
		for i, k := range keys {
			if i > 0 {
				b.WriteByte(',')
			}
			kb, _ := json.Marshal(k)
			b.Write(kb)
			b.WriteByte(':')
			vb, err := v.m[k].MarshalJSON()
			if err != nil {
				return nil, err
			}
			b.Write(vb)
		}
		b.WriteByte('}')
		return []byte(b.String()), nil
	}
	return nil, fmt.Errorf("expr: cannot write %s as JSON", v.k)
}

// Limits bound values made from JSON.
type Limits struct {
	Text  int // bytes per text
	Items int // items per list or map
	Depth int // nesting of lists and maps
}

// FromJSON turns decoded JSON (from encoding/json with UseNumber or plain
// float64 numbers) into a Value, refusing anything over the limits.
func FromJSON(x any, lim Limits) (Value, error) {
	return fromJSON(x, lim, 0)
}

func fromJSON(x any, lim Limits, depth int) (Value, error) {
	switch t := x.(type) {
	case nil:
		return NullValue(), nil
	case bool:
		return BoolValue(t), nil
	case float64:
		return NumValue(t), nil
	case json.Number:
		f, err := t.Float64()
		if err != nil {
			return Value{}, fmt.Errorf("number %s: %v", t, err)
		}
		return NumValue(f), nil
	case string:
		if lim.Text > 0 && len(t) > lim.Text {
			return Value{}, fmt.Errorf("text longer than %d bytes", lim.Text)
		}
		return TextValue(t), nil
	case []any:
		if lim.Depth > 0 && depth >= lim.Depth {
			return Value{}, fmt.Errorf("nested deeper than %d", lim.Depth)
		}
		if lim.Items > 0 && len(t) > lim.Items {
			return Value{}, fmt.Errorf("list has more than %d items", lim.Items)
		}
		l := make([]Value, len(t))
		for i, it := range t {
			v, err := fromJSON(it, lim, depth+1)
			if err != nil {
				return Value{}, fmt.Errorf("[%d]: %w", i, err)
			}
			l[i] = v
		}
		return ListValue(l), nil
	case map[string]any:
		if lim.Depth > 0 && depth >= lim.Depth {
			return Value{}, fmt.Errorf("nested deeper than %d", lim.Depth)
		}
		if lim.Items > 0 && len(t) > lim.Items {
			return Value{}, fmt.Errorf("map has more than %d keys", lim.Items)
		}
		m := make(map[string]Value, len(t))
		for k, it := range t {
			v, err := fromJSON(it, lim, depth+1)
			if err != nil {
				return Value{}, fmt.Errorf("%s: %w", k, err)
			}
			m[k] = v
		}
		return MapValue(m), nil
	}
	return Value{}, fmt.Errorf("unsupported JSON value %T", x)
}
