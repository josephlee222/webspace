package pyjson

import (
	"encoding/json"
	"math"
	"os"
	"strconv"
	"testing"
)

// testdata/format.json is what Python 3 makes of the same floats and JSON
// texts: repr, round, json.dumps. It does not change with this code.
type formatFixture struct {
	Floats []struct {
		X, Repr, Round5, Round2, R string
	}
	JSON []struct {
		Text, Compact, Indent, Dumps string
	}
	Repr []struct {
		S, Repr string
	}
}

func loadFixture(t *testing.T) formatFixture {
	t.Helper()
	data, err := os.ReadFile("testdata/format.json")
	if err != nil {
		t.Fatal(err)
	}
	var f formatFixture
	if err := json.Unmarshal(data, &f); err != nil {
		t.Fatal(err)
	}
	return f
}

func TestFloatsLikePython(t *testing.T) {
	f := loadFixture(t)
	if len(f.Floats) < 400 {
		t.Fatalf("only %d floats in the fixture", len(f.Floats))
	}
	for _, c := range f.Floats {
		x, err := strconv.ParseFloat(c.X, 64)
		if err != nil {
			t.Fatalf("%s: %v", c.X, err)
		}
		if got := Repr(x); got != c.Repr {
			t.Errorf("Repr(%s) = %s, Python %s", c.X, got, c.Repr)
		}
		if got := Repr(Round(x, 5)); got != c.Round5 {
			t.Errorf("Round(%s, 5) = %s, Python %s", c.Repr, got, c.Round5)
		}
		if got := Repr(Round(x, 2)); got != c.Round2 {
			t.Errorf("Round(%s, 2) = %s, Python %s", c.Repr, got, c.Round2)
		}
		if got := Repr(RF(x)); got != c.R {
			t.Errorf("RF(%s) = %s, Python r() %s", c.Repr, got, c.R)
		}
	}
}

func TestJSONLikePython(t *testing.T) {
	for _, c := range loadFixture(t).JSON {
		v, err := Parse([]byte(c.Text))
		if err != nil {
			t.Fatalf("Parse(%s): %v", c.Text, err)
		}
		if got := string(Compact(v)); got != c.Compact {
			t.Errorf("Compact(%s)\n got  %s\n want %s", c.Text, got, c.Compact)
		}
		if got := string(Indent(v, 2)); got != c.Indent {
			t.Errorf("Indent(%s)\n got  %s\n want %s", c.Text, got, c.Indent)
		}
		if got := string(Dumps(v)); got != c.Dumps {
			t.Errorf("Dumps(%s)\n got  %s\n want %s", c.Text, got, c.Dumps)
		}
	}
}

func TestReprStringLikePython(t *testing.T) {
	for _, c := range loadFixture(t).Repr {
		if got := ReprString(c.S); got != c.Repr {
			t.Errorf("ReprString(%q) = %s, Python %s", c.S, got, c.Repr)
		}
	}
}

func TestNumbersKeepTheirKind(t *testing.T) {
	v, err := Parse([]byte(`{"i": 3, "f": 3.0, "z": 0, "e": 1e2}`))
	if err != nil {
		t.Fatal(err)
	}
	o := v.(*Object)
	for k, want := range map[string]any{"i": Int(3), "f": Float(3), "z": Int(0), "e": Float(100)} {
		if got, _ := o.Get(k); got != want {
			t.Errorf("%s = %#v, want %#v", k, got, want)
		}
	}
	// gltfgen.r: an int stays an int, but zero of either kind is 0.0.
	if R(Int(3)) != Int(3) || R(Int(0)) != Float(0) || R(Float(-0.000001)) != Float(0) {
		t.Errorf("R: %v %v %v", R(Int(3)), R(Int(0)), R(Float(-0.000001)))
	}
	if math.Signbit(RF(math.Copysign(0, -1))) {
		t.Error("RF keeps -0.0")
	}
	if !Equal(Int(1), Float(1)) || Equal(Int(1), "1") || !Equal([]any{Int(1)}, []any{Float(1)}) {
		t.Error("Equal does not follow Python's ==")
	}
}

func TestParseRefuses(t *testing.T) {
	for _, text := range []string{``, `{`, `[1,]`, `{"a" 1}`, `{"a":1}x`, `"tab	in"`, `01`, `{'a': 1}`, `[1 2]`} {
		if _, err := Parse([]byte(text)); err == nil {
			t.Errorf("Parse(%q) took it", text)
		}
	}
}

func TestObjectKeepsOrder(t *testing.T) {
	o := NewObject("b", Int(1), "a", Int(2))
	o.Set("b", Int(3))
	o.Set("c", Int(4))
	o.Delete("a")
	if got := string(Compact(o)); got != `{"b":3,"c":4}` {
		t.Errorf("got %s", got)
	}
}
