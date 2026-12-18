package expr

import "testing"

// FuzzExpr compiles and evaluates arbitrary text: it must never panic, and a
// compiled expression must stay within MaxParts.
func FuzzExpr(f *testing.F) {
	for _, s := range []string{
		"1 + 2 * 3", "player.score >= 500 and phase == 'asking'", "data.questions[0].text",
		"[1, [2, 3]][1][0]", "max(picked) + len('x')", "not (a or b)", "'a' + 1 + [1]", "-(-(-1))",
		"{{", "1e999", "contains([1,2], 2)", "a.b.c(1)", "round % 0",
	} {
		f.Add(s)
	}
	env := testEnv()
	f.Fuzz(func(t *testing.T, src string) {
		e, err := Compile(src, Builtins)
		if err != nil {
			return
		}
		if e.Parts() > MaxParts {
			t.Fatalf("%q has %d parts", src, e.Parts())
		}
		_, _ = e.Eval(env)
		if tp, err := CompileTemplate(src, Builtins); err == nil {
			_, _ = tp.Render(env)
		}
	})
}
