package logic

import (
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/contract"
)

// The JSON Schema files in docs/schemas are for authors' editors; these
// tests keep them in step with the Go types and the action table.

func readSchema(t *testing.T, name string) map[string]any {
	t.Helper()
	b, err := os.ReadFile(filepath.Join("..", "..", "..", "docs", "schemas", name))
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	if err := json.Unmarshal(b, &m); err != nil {
		t.Fatalf("%s: %v", name, err)
	}
	return m
}

func jsonFields(t reflect.Type) []string {
	var out []string
	for i := 0; i < t.NumField(); i++ {
		tag := strings.Split(t.Field(i).Tag.Get("json"), ",")[0]
		if tag != "" && tag != "-" {
			out = append(out, tag)
		}
	}
	sort.Strings(out)
	return out
}

func props(t *testing.T, m map[string]any, path ...string) []string {
	t.Helper()
	cur := any(m)
	for _, p := range path {
		mm, ok := cur.(map[string]any)
		if !ok {
			t.Fatalf("schema path %v: not an object at %q", path, p)
		}
		cur = mm[p]
	}
	mm, _ := cur.(map[string]any)
	keys := sortedKeys(mm)
	return keys
}

func sameList(t *testing.T, what string, got, want []string) {
	t.Helper()
	if strings.Join(got, ",") != strings.Join(want, ",") {
		t.Errorf("%s: schema has %v, Go has %v", what, got, want)
	}
}

func TestPublicSchemaMatchesTypes(t *testing.T) {
	s := readSchema(t, "logic.schema.json")
	sameList(t, "logic.json", props(t, s, "properties"), jsonFields(reflect.TypeOf(Public{})))
	for name, typ := range map[string]reflect.Type{"things": reflect.TypeOf(Thing{}), "lights": reflect.TypeOf(Light{}),
		"zones": reflect.TypeOf(Zone{}), "interactables": reflect.TypeOf(Interactable{}),
		"panes": reflect.TypeOf(Pane{}), "sounds": reflect.TypeOf(Sound{})} {
		sameList(t, name, props(t, s, "properties", name, "additionalProperties", "properties"), jsonFields(typ))
	}
	if f := props(t, s, "properties", "format"); len(f) != 1 {
		t.Errorf("format: %v", f)
	}
}

func TestRulesSchemaMatchesTypes(t *testing.T) {
	s := readSchema(t, "rules.schema.json")
	sameList(t, "rules.json", props(t, s, "properties"), jsonFields(reflect.TypeOf(Rules{})))
	sameList(t, "rule", props(t, s, "properties", "rules", "items", "properties"), jsonFields(reflect.TypeOf(Rule{})))
	sameList(t, "state", props(t, s, "$defs", "state", "properties"), jsonFields(reflect.TypeOf(StateDef{})))

	// Events.
	rule := s["properties"].(map[string]any)["rules"].(map[string]any)["items"].(map[string]any)
	var events []string
	for _, e := range rule["properties"].(map[string]any)["when"].(map[string]any)["enum"].([]any) {
		events = append(events, e.(string))
	}
	sort.Strings(events)
	sameList(t, "events", events, sortedKeys(eventFilters))

	// Actions: one schema per verb, with the verb's parameters.
	one := s["$defs"].(map[string]any)["action"].(map[string]any)["oneOf"].([]any)
	seen := map[string]bool{}
	for _, a := range one {
		p := a.(map[string]any)["properties"].(map[string]any)
		req := a.(map[string]any)["required"].([]any)
		verb := req[0].(string)
		seen[verb] = true
		spec, ok := verbs[verb]
		if !ok {
			t.Errorf("schema verb %q is not an action", verb)
			continue
		}
		var params []string
		for k := range p {
			if k != verb {
				params = append(params, k)
			}
		}
		sort.Strings(params)
		sameList(t, "action "+verb, params, sortedKeys(spec.params))
		var required []string
		for _, r := range req[1:] {
			required = append(required, r.(string))
		}
		sort.Strings(required)
		var want []string
		for _, k := range sortedKeys(spec.params) {
			if spec.params[k].required {
				want = append(want, k)
			}
		}
		sameList(t, "required of "+verb, required, want)
	}
	for v := range verbs {
		if !seen[v] {
			t.Errorf("action %q is missing from rules.schema.json", v)
		}
	}
}

func TestPaneSchemaMatchesChecks(t *testing.T) {
	s := readSchema(t, "pane.schema.json")
	defs := s["$defs"].(map[string]any)
	for _, kind := range contract.PaneKinds {
		if _, ok := defs[kind]; !ok {
			t.Errorf("schema has no block %q", kind)
			continue
		}
		want := append([]string{kind}, paneFieldsOf(kind)...)
		sort.Strings(want)
		sameList(t, "pane block "+kind, props(t, s, "$defs", kind, "properties"), want)
	}
	items := defs["blocks"].(map[string]any)["items"].(map[string]any)["oneOf"].([]any)
	if len(items) != len(contract.PaneKinds) {
		t.Errorf("schema blocks list %d kinds, the checks %d", len(items), len(contract.PaneKinds))
	}
}
