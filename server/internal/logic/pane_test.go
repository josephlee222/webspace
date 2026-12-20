package logic

import (
	"strings"
	"testing"
)

func TestPaneDocumentGood(t *testing.T) {
	info, problems := CheckPaneDocument([]byte(`{"format": "webspace-pane/1", "size": [4, 2.25], "title": "Q {{vars.round}}",
	  "blocks": [{"heading": "Question {{vars.round}}"}, {"text": "**{{data.q}}**"},
	    {"countdown": "question", "seconds": 20},
	    {"choices": "data.options", "name": "answer", "columns": 2, "selected": "me.answer", "correct": "data.correct"},
	    {"row": [{"button": "Start", "name": "start", "value": "go"}, {"spacer": 8}]},
	    {"table": "data.top", "columns": ["name", "score"], "titles": ["Player", "Points"]}, {"image": "images/a.png"},
	    {"slides": ["a.png", "{{data.pic}}"], "seconds": 4}, {"progress": "data.done", "of": "data.total"}]}`))
	if len(problems) > 0 || info == nil {
		t.Fatalf("problems: %v", problems)
	}
	if info.Blocks != 11 || info.Width != 4 || strings.Join(info.Timers, ",") != "question" ||
		strings.Join(info.Buttons, ",") != "answer,start" {
		t.Fatalf("info %+v", info)
	}
}

func TestPaneEachIfAndEnabled(t *testing.T) {
	info, problems := CheckPaneDocument([]byte(`{"format": "webspace-pane/1",
	  "blocks": [{"heading": "Your plots", "if": "!data.empty"},
	    {"each": "data.plots", "blocks": [{"row": [{"text": "{{item.crop}} {{item}}"},
	      {"button": "Harvest", "name": "harvest", "value": "{{item.index}}", "enabled": "item.ready"}]}]},
	    {"each": "data.seeds", "as": "seed", "blocks": [{"image": "{{seed.picture}}", "if": "seed.owned"},
	      {"choices": "seed.kinds", "name": "kind", "enabled": "!me.busy"}]}]}`))
	if len(problems) > 0 || info == nil {
		t.Fatalf("problems: %v", problems)
	}
	if info.Blocks != 8 || strings.Join(info.Buttons, ",") != "harvest,kind" {
		t.Fatalf("info %+v", info)
	}
	for _, c := range []struct{ doc, want string }{
		{`{"each": "data.p", "blocks": [{"text": "{{seed.x}}"}]}`, "{{seed.x}}"},
		{`{"each": "data.p", "as": "data", "blocks": []}`, "must not be data"},
		{`{"each": "data.p", "as": "a b", "blocks": []}`, ".as must be a name"},
		{`{"each": "item.p", "blocks": []}`, "blocks[0].each must be a binding"},
		{`{"each": "data.p"}`, "blocks[0].blocks must be a list"},
		{`{"text": "{{item.x}}"}`, "{{item.x}}"},
		{`{"text": "a", "if": "data.x == 1"}`, ".if must be a binding"},
		{`{"text": "a", "enabled": "data.x"}`, `"enabled" is not a field of a text block`},
		{`{"each": "data.p", "blocks": [{"each": "item.q", "blocks": [{"each": "item.r", "blocks": [{"each": "item.s", "blocks": []}]}]}]}`, "nest deeper"},
	} {
		_, problems := CheckPaneDocument([]byte(`{"format": "webspace-pane/1", "blocks": [` + c.doc + `]}`))
		if !strings.Contains(strings.Join(problems, "\n"), c.want) {
			t.Errorf("%s: want %q in %v", c.doc, c.want, problems)
		}
	}
}

func TestPaneTableWithoutTitlesIsNoted(t *testing.T) {
	info, problems := CheckPaneDocument([]byte(`{"format": "webspace-pane/1",
	  "blocks": [{"table": "data.top", "columns": ["name", "score"]}]}`))
	if len(problems) > 0 || info == nil {
		t.Fatalf("problems: %v", problems)
	}
	if len(info.Notes) != 1 || !strings.Contains(info.Notes[0], "no titles") {
		t.Fatalf("notes %q", info.Notes)
	}
}

func TestPaneDocumentProblems(t *testing.T) {
	for _, c := range []struct{ doc, want string }{
		{`{"format": "webspace-logic/1"}`, "format must be"},
		{`[]`, "not a JSON object"},
		{`{"format": "webspace-pane/1", "blocks": [{"video": "a"}]}`, "no known kind"},
		{`{"format": "webspace-pane/1", "blocks": [{"heading": "a", "text": "b"}]}`, "more than one kind"},
		{`{"format": "webspace-pane/1", "blocks": [{"image": "logic/q.json"}]}`, "server-only logic/"},
		{`{"format": "webspace-pane/1", "blocks": [{"image": "../x.png"}]}`, "leaves the space"},
		{`{"format": "webspace-pane/1", "blocks": [{"text": "{{player.name}}"}]}`, "{{player.name}}"},
		{`{"format": "webspace-pane/1", "blocks": [{"button": "Go"}]}`, "blocks[0].name"},
		{`{"format": "webspace-pane/1", "blocks": [{"button": "Go", "name": "go", "colour": "red"}]}`, `"colour" is not a field`},
		{`{"format": "webspace-pane/1", "size": [40, 1], "blocks": []}`, "size[0]"},
		{`{"format": "webspace-pane/1", "blocks": [{"table": "data.t", "columns": ["a", "b"], "titles": ["A"]}]}`, "one heading for each column"},
		{`{"format": "webspace-pane/1", "blocks": [{"row": [{"row": [{"row": [{"row": [{"spacer": 1}]}]}]}]}]}`, "nest deeper"},
		{`{"format": "webspace-pane/1", "blocks": [` + strings.Repeat(`{"spacer": 1},`, 64) + `{"spacer": 1}]}`, "more than 64 blocks"},
		{`{"format": "webspace-pane/1", "blocks": [` + strings.Repeat(`{"text": "`+strings.Repeat("a", 1000)+`"},`, 4) + `{"text": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]}`, "4096 bytes of text"},
	} {
		_, problems := CheckPaneDocument([]byte(c.doc))
		if !strings.Contains(strings.Join(problems, "\n"), c.want) {
			t.Errorf("%s: want %q in %v", c.doc[:min(len(c.doc), 60)], c.want, problems)
		}
	}
}

func TestPaneTexture(t *testing.T) {
	for _, c := range []struct {
		w, h, ppm float64
		want      [2]int
	}{
		{2, 1.125, 256, [2]int{512, 288}},
		{2.4, 1, 256, [2]int{614, 256}},
		{8, 4.5, 256, [2]int{1024, 576}}, // shrunk to 1024 a side
		{0.5, 4, 512, [2]int{128, 1024}},
	} {
		if got := paneTexture(c.w, c.h, c.ppm); got != c.want {
			t.Errorf("paneTexture(%v, %v, %v) = %v, want %v", c.w, c.h, c.ppm, got, c.want)
		}
	}
}

func TestPanePinIsForTheDocumentsOwnBlocks(t *testing.T) {
	_, problems := CheckPaneDocument([]byte(`{"format": "webspace-pane/1", "blocks": [{"text": "Pick"},
	  {"row": [{"button": "Back", "name": "back"}, {"button": "Bye", "name": "bye", "style": "plain"}], "pin": "bottom"}]}`))
	if len(problems) > 0 {
		t.Fatalf("problems: %v", problems)
	}
	for _, c := range []struct{ doc, want string }{
		{`{"row": [{"button": "Back", "name": "back", "pin": "bottom"}]}`, "blocks[0].row[0].pin is for the document's own blocks"},
		{`{"button": "Bye", "name": "bye", "pin": "top"}`, "blocks[0].pin must be one of bottom"},
	} {
		_, problems := CheckPaneDocument([]byte(`{"format": "webspace-pane/1", "blocks": [` + c.doc + `]}`))
		if !strings.Contains(strings.Join(problems, "\n"), c.want) {
			t.Errorf("%s: want %q in %v", c.doc, c.want, problems)
		}
	}
}

func TestPaneStepperIsReadAsInput(t *testing.T) {
	info, problems := CheckPaneDocument([]byte(`{"format": "webspace-pane/1", "blocks": [
	  {"row": [{"stepper": "carrot", "min": 1, "max": 9, "default": 2},
	           {"button": "Buy {{input.carrot}}", "name": "buy_carrot", "value": "{{input.carrot}}"}]},
	  {"stepper": "spare"}]}`))
	if len(problems) > 0 {
		t.Fatalf("problems: %v", problems)
	}
	if !strings.Contains(strings.Join(info.Notes, "\n"), "stepper spare is not read") {
		t.Errorf("notes: %v", info.Notes)
	}
	for _, c := range []struct{ doc, want string }{
		{`{"text": "{{input.tomato}}"}`, "{{input.tomato}}: the document has no stepper named tomato"},
		{`{"stepper": "n", "min": 5, "max": 2}`, "blocks[0].max must not be less than min"},
		{`{"stepper": "n", "max": 4, "default": 7}`, "blocks[0].default must be from min to max"},
		{`{"stepper": "n", "max": 1.5}`, "blocks[0].max must be a whole number from 0 to 999"},
		{`{"stepper": "n", "step": 2}`, `"step" is not a field of a stepper block`},
		{`{"stepper": "n"}, {"stepper": "n"}`, "blocks[1].stepper: another stepper is named n"},
		{`{"each": "data.x", "as": "input", "blocks": []}`, "blocks[0].as must not be data, vars, state, me or input"},
	} {
		_, problems := CheckPaneDocument([]byte(`{"format": "webspace-pane/1", "blocks": [` + c.doc + `]}`))
		if !strings.Contains(strings.Join(problems, "\n"), c.want) {
			t.Errorf("%s: want %q in %v", c.doc, c.want, problems)
		}
	}
}

// A rating (0.4.0) is 3 to 5 stars that press a pane button.
func TestPaneRating(t *testing.T) {
	info, problems := CheckPaneDocument([]byte(`{"format": "webspace-pane/1", "blocks": [
	  {"rating": "vote", "of": 5, "selected": "me.my_vote", "enabled": "!me.voted"}]}`))
	if len(problems) > 0 {
		t.Fatalf("problems: %v", problems)
	}
	if len(info.Buttons) != 1 || info.Buttons[0] != "vote" {
		t.Errorf("buttons %v", info.Buttons)
	}
	for _, c := range []struct{ doc, want string }{
		{`{"rating": "vote", "of": 7}`, "blocks[0].of must be a whole number from 3 to 5"},
		{`{"rating": "vote", "of": 4.5}`, "blocks[0].of must be a whole number from 3 to 5"},
		{`{"rating": "no way"}`, "blocks[0].rating"},
		{`{"rating": "vote", "selected": "nope"}`, "blocks[0].selected"},
		{`{"rating": "vote", "min": 1}`, `"min" is not a field of a rating block`},
	} {
		_, problems := CheckPaneDocument([]byte(`{"format": "webspace-pane/1", "blocks": [` + c.doc + `]}`))
		if !strings.Contains(strings.Join(problems, "\n"), c.want) {
			t.Errorf("%s: want %q in %v", c.doc, c.want, problems)
		}
	}
}
