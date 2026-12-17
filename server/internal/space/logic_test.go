package space

import (
	"strings"
	"testing"
)

const (
	logicPublic = `{"format": "webspace-logic/1", "things": {"door": {"nodes": ["Door"]}}}`
	logicRules  = `{"format": "webspace-rules/1", "vars": {"open": false},
		"rules": [{"when": "room.start", "do": [{"hide": "door"}]}]}`
)

func TestValidateLogic(t *testing.T) {
	scene := glb(48)
	manifest := `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"logic":"logic.json"}`
	dir := writeSpace(t, manifest, map[string][]byte{"s.glb": scene, "logic.json": []byte(logicPublic),
		"logic/rules.json": []byte(logicRules)})
	rep := mustValidate(t, dir)
	if !rep.OK() {
		t.Fatalf("problems: %q", rep.Problems)
	}
	if !strings.Contains(strings.Join(rep.Notes, "\n"), "logic: 1 things") {
		t.Errorf("notes = %q", rep.Notes)
	}
	p, problems, err := LoadLogic(dir)
	if err != nil || len(problems) > 0 || p == nil || !p.HasRules() {
		t.Errorf("LoadLogic = %v, %q, %v", p, problems, err)
	}
}

func TestValidateLogicProblems(t *testing.T) {
	scene := glb(48)
	cases := []struct {
		manifestLogic string
		files         map[string]string
		want          string
	}{
		{`"logic":"logic.json"`, map[string]string{}, "logic: logic.json: file not found"},
		{`"logic":"logic/public.json"`, map[string]string{"logic/public.json": logicPublic}, "server-only logic/ folder"},
		{`"logic":"../x.json"`, map[string]string{}, "outside the space folder"},
		{``, map[string]string{"logic/rules.json": logicRules}, `space.json has no "logic" file`},
		{`"logic":"logic.json"`, map[string]string{"logic.json": logicPublic,
			"logic/rules.json": `{"format": "webspace-rules/1", "rules": [{"when": "room.start", "do": [{"hide": "gate"}]}]}`},
			`hide "gate" is not a thing`},
	}
	for _, c := range cases {
		m := `{"format":"webspace/1","title":"T","scene":{"url":"s.glb"}`
		if c.manifestLogic != "" {
			m += "," + c.manifestLogic
		}
		m += "}"
		files := map[string][]byte{"s.glb": scene}
		for k, v := range c.files {
			files[k] = []byte(v)
		}
		wantProblem(t, mustValidate(t, writeSpace(t, m, files)), c.want)
	}
}
