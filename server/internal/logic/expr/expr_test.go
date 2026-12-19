package expr

import (
	"errors"
	"strings"
	"testing"
)

type mapEnv map[string]Value

func (m mapEnv) Lookup(path []string) (Value, error) {
	v, ok := m[strings.Join(path, ".")]
	if !ok {
		return Value{}, errors.New("unknown name " + strings.Join(path, "."))
	}
	return v, nil
}

func testEnv() mapEnv {
	return mapEnv{
		"round":         NumValue(3),
		"phase":         TextValue("asking"),
		"open":          BoolValue(true),
		"player.score":  NumValue(500),
		"player.answer": TextValue(""),
		"event.value":   TextValue("b"),
		"picked":        ListValue([]Value{NumValue(4), NumValue(9), NumValue(1)}),
		"data.questions": ListValue([]Value{
			MapValue(map[string]Value{"text": TextValue("2+2?"), "answer": TextValue("b")}),
		}),
	}
}

func TestEval(t *testing.T) {
	cases := []struct {
		src  string
		want string // JSON of the result
	}{
		{"1 + 2 * 3", "7"},
		{"(1 + 2) * 3", "9"},
		{"-round + 1", "-2"},
		{"7 % 4", "3"},
		{"10 / 4", "2.5"},
		{"round == 3 and phase == 'asking'", "true"},
		{"phase != \"asking\" or open", "true"},
		{"not open", "false"},
		{"player.answer == '' and player.score >= 500", "true"},
		{"'Q' + round", `"Q3"`},
		{"round + ' of 8'", `"3 of 8"`},
		{"len(picked)", "3"},
		{"len('héllo')", "5"},
		{"picked[1]", "9"},
		{"max(picked)", "9"},
		{"min(4, 2, 8)", "2"},
		{"contains(picked, 9)", "true"},
		{"contains('banana', 'nan')", "true"},
		{"data.questions[0].text", `"2+2?"`},
		{"data.questions[0]['answer'] == event.value", "true"},
		{"[1, 'a', true]", `[1,"a",true]`},
		{"[] + [1] + [2]", "[1,2]"},
		{"floor(2.7) + ceil(2.1) + round(2.5) + abs(-1)", "9"},
		{"number('12.5') + 1", "13.5"},
		{"number('x', 1)", "1"},
		{"number('4', 1)", "4"},
		{"number(null, 1)", "1"},
		{"text(round) + text(true)", `"3true"`},
		{"'a' < 'b'", "true"},
		{"null == null", "true"},
		{"1 == '1'", "false"},
		{"false and 1/0 == 1", "false"}, // short circuit
		{"1e3 + .5", "1000.5"},
	}
	env := testEnv()
	for _, c := range cases {
		e, err := Compile(c.src, Builtins)
		if err != nil {
			t.Errorf("%s: compile: %v", c.src, err)
			continue
		}
		v, err := e.Eval(env)
		if err != nil {
			t.Errorf("%s: eval: %v", c.src, err)
			continue
		}
		got, _ := v.MarshalJSON()
		if string(got) != c.want {
			t.Errorf("%s = %s, want %s", c.src, got, c.want)
		}
	}
}

func TestCompileErrors(t *testing.T) {
	cases := map[string]string{
		"1 +":       "unexpected end",
		"a = 1":     "use ==",
		"a && b":    "use and, or, not",
		"f(1)":      "unknown function f()",
		"len(1, 2)": "len() takes 1 argument",
		"'open":     "not closed",
		"1 < 2 < 3": "cannot be chained",
		"(1":        "expected \")\"",
		"a.":        "expected a name",
		"1 2":       "unexpected \"2\"",
		"'\\q'":     "unknown escape",
		strings.Repeat("(", 40) + "1" + strings.Repeat(")", 40): "nested deeper",
		strings.Repeat("1+", 200) + "1":                         "more than 256 parts",
	}
	for src, want := range cases {
		_, err := Compile(src, Builtins)
		if err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("Compile(%q) error = %v, want %q", src, err, want)
		}
	}
	if _, err := Compile(strings.Repeat(" ", MaxSource+1), Builtins); err == nil {
		t.Error("over-long source compiled")
	}
}

func TestEvalErrors(t *testing.T) {
	cases := map[string]string{
		"1 / 0":                  "division by zero",
		"round and true":         "and needs true or false",
		"not 1":                  "not needs true or false",
		"1 < 'a'":                "cannot compare",
		"picked[3]":              "outside the list",
		"picked[0.5]":            "whole number",
		"picked - 1":             "cannot use -",
		"data.questions[0].nope": "no field",
		"missing + 1":            "unknown name missing",
		"max([])":                "empty list",
		"number('x')":            "not a number",
		"1e308 * 10":             "out of range",
	}
	env := testEnv()
	for src, want := range cases {
		e, err := Compile(src, Builtins)
		if err != nil {
			t.Errorf("%s: compile: %v", src, err)
			continue
		}
		_, err = e.Eval(env)
		if err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("%s: error = %v, want %q", src, err, want)
		}
	}
}

func TestNames(t *testing.T) {
	e, err := Compile("player.score + round + data.questions[0].text + timer.left('q')", map[string]*Func{
		"timer.left": {Min: 1, Max: 1, Fn: func(Env, []Value) (Value, error) { return NumValue(0), nil }},
	})
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for _, p := range e.Names() {
		got = append(got, strings.Join(p, "."))
	}
	if strings.Join(got, " ") != "player.score round data.questions" {
		t.Errorf("Names = %v", got)
	}
}

func TestTemplate(t *testing.T) {
	tp, err := CompileTemplate("Question {{round}} of {{len(picked) + 5}}!", Builtins)
	if err != nil {
		t.Fatal(err)
	}
	s, err := tp.Render(testEnv())
	if err != nil || s != "Question 3 of 8!" {
		t.Errorf("Render = %q, %v", s, err)
	}
	plain, _ := CompileTemplate("no parts", Builtins)
	if s, _ := plain.Render(nil); s != "no parts" {
		t.Errorf("plain = %q", s)
	}
	for src, want := range map[string]string{
		"{{round":                   "not closed",
		"a }} b":                    "without {{",
		"{{1 +}}":                   "at 6",
		strings.Repeat("{{1}}", 17): "more than 16",
	} {
		if _, err := CompileTemplate(src, Builtins); err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("CompileTemplate(%q) = %v, want %q", src, err, want)
		}
	}
}

func TestFromJSONLimits(t *testing.T) {
	lim := Limits{Text: 4, Items: 2, Depth: 2}
	if _, err := FromJSON([]any{"abcde"}, lim); err == nil {
		t.Error("long text accepted")
	}
	if _, err := FromJSON([]any{1.0, 2.0, 3.0}, lim); err == nil {
		t.Error("long list accepted")
	}
	if _, err := FromJSON([]any{[]any{[]any{}}}, lim); err == nil {
		t.Error("deep list accepted")
	}
	v, err := FromJSON(map[string]any{"a": []any{true, nil}}, lim)
	if err != nil {
		t.Fatal(err)
	}
	if b, _ := v.MarshalJSON(); string(b) != `{"a":[true,null]}` {
		t.Errorf("round trip = %s", b)
	}
}

func TestFormatNum(t *testing.T) {
	for n, want := range map[float64]string{3: "3", -0.5: "-0.5", 1e20: "1e+20", 0.25: "0.25"} {
		if got := FormatNum(n); got != want {
			t.Errorf("FormatNum(%v) = %s, want %s", n, got, want)
		}
	}
}
