package room

import (
	"strings"
	"testing"

	"github.com/josephlee222/webspace/server/internal/logic"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
)

// Prop sets (v0.3 M18) go to version 4 apps: the whole set when they join,
// then the items that change; a press names the item by index. min_app
// turns older apps away with a message naming the version.
func TestSetsOverTheWireAndMinApp(t *testing.T) {
	pub := `{"format": "webspace-logic/1", "min_app": "0.3.0",
		"sets": {"plots": {"positions": [[0,0,0], [4,0,0]], "models": {"sign": "sign.glb", "soil": "soil.glb"},
			"initial": "sign", "prompts": {"sign": "Buy"}}}}`
	rules := `{"format": "webspace-rules/1", "rules": [{"when": "interact", "target": "plots", "do": [
		{"set_item": "plots", "index": "event.index", "model": "'soil'", "label": "{{player.name}}"}]}]}`
	p, problems := logic.LoadBytes([]byte(pub), []byte(rules), nil)
	if len(problems) > 0 {
		t.Fatal(problems)
	}
	m := newManager(t, Options{Logic: func(string) (*logic.Program, []string) { return p, nil }})
	a := newLogicFake(t, "a")
	a.Protocol, a.Version = PortalProtocol, "0.3.0 (Linux)"
	r, _ := join(t, m, plaza, a)
	full := a.nextState(func(protogo.LogicState) bool { return true })
	if len(full.Sets) != 1 || !full.Sets[0].Full || len(full.Sets[0].Items) != 2 || full.Sets[0].Items[1].Model != "sign" {
		t.Fatalf("full sets %+v", full.Sets)
	}
	moveTo(r, a, 1, [3]float64{4, 0, 0})
	r.Logic(a.Client, protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: "plots", HasIndex: true, Index: 1})
	st := a.nextState(func(s protogo.LogicState) bool { return len(s.Sets) > 0 })
	want := protogo.LogicSetItem{Index: 1, Model: "soil", Label: "name-a"}
	if len(st.Sets) != 1 || st.Sets[0].Full || len(st.Sets[0].Items) != 1 || st.Sets[0].Items[0] != want {
		t.Fatalf("changed sets %+v", st.Sets)
	}

	old := newLogicFake(t, "old")
	old.Protocol, old.Version = PortalProtocol, "0.2.1 (Android)"
	if _, err := m.Join(plaza, old.Client); err != nil {
		t.Fatal(err)
	}
	reason, msg, ok := protogo.ReadKick(old.next(wsproto.MessageKick))
	if !ok || reason != wsproto.KickReasonProtocolMismatch || !strings.Contains(msg, "0.3.0 or newer") {
		t.Fatalf("old app kick %v %q", reason, msg)
	}
}
