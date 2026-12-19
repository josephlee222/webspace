package room

import (
	"errors"
	"fmt"
	"testing"
	"time"

	protogo "github.com/josephlee222/webspace/proto/go"
	"github.com/josephlee222/webspace/proto/go/wsproto"
)

func rolesOf(m map[string]Role) func(string) Role {
	return func(k string) Role { return m[k] }
}

func TestModeratorMutesAndRemoves(t *testing.T) {
	m := newManager(t, Options{Roles: rolesOf(map[string]Role{"mod": RoleModerator, "boss": RoleOwner})})
	mod, x, boss := newFake(t, "mod"), newFake(t, "x"), newFake(t, "boss")
	r, _ := join(t, m, plaza, mod)
	join(t, m, plaza, x)
	join(t, m, plaza, boss)

	if err := m.Moderate("/plaza", "mod", "x", ActionMute); err != nil {
		t.Fatal(err)
	}
	if code, _, _ := protogo.ReadError(x.next(wsproto.MessageError)); code != wsproto.ErrorCodeNotAllowed {
		t.Fatalf("muted person told %v", code)
	}
	r.Chat(x.Client, "can anyone hear me")
	if code, _, _ := protogo.ReadError(x.next(wsproto.MessageError)); code != wsproto.ErrorCodeNotAllowed {
		t.Fatalf("muted chat answered %v", code)
	}
	r.Chat(mod.Client, "after the mute")
	mod.next(wsproto.MessageChat) // its own line back
	if _, text, _ := protogo.ReadChat(x.next(wsproto.MessageChat)); text != "after the mute" {
		t.Fatalf("x saw %q first: the muted line went out", text)
	}
	if err := m.Moderate("/plaza", "mod", "x", ActionUnmute); err != nil {
		t.Fatal(err)
	}
	r.Chat(x.Client, "back")
	if _, text, _ := protogo.ReadChat(mod.next(wsproto.MessageChat)); text != "back" {
		t.Fatalf("after unmute %q", text)
	}

	for _, c := range []struct{ actor, target, action string }{
		{"mod", "boss", ActionKick}, // a moderator can't touch the owner
		{"x", "mod", ActionMute},    // nor anyone without a role
		{"mod", "mod", ActionKick},
	} {
		if err := m.Moderate("/plaza", c.actor, c.target, c.action); !errors.Is(err, ErrNotAllowed) {
			t.Errorf("%+v: %v", c, err)
		}
	}
	if err := m.Moderate("/plaza", "mod", "x", "ban"); !errors.Is(err, ErrBadAction) {
		t.Errorf("unknown action %v", err)
	}
	if err := m.Moderate("/gallery", "mod", "x", ActionKick); !errors.Is(err, ErrNotInRoom) {
		t.Errorf("other space %v", err)
	}

	if err := m.Moderate("/plaza", "boss", "mod", ActionKick); err != nil {
		t.Fatal(err)
	}
	if reason, _, _ := protogo.ReadKick(mod.next(wsproto.MessageKick)); reason != wsproto.KickReasonKicked {
		t.Fatalf("kick reason %v", reason)
	}
	if err := m.Moderate("/plaza", "mod", "x", ActionKick); !errors.Is(err, ErrNotInRoom) {
		t.Errorf("a removed moderator still acts: %v", err)
	}
}

func TestReportContextKeepsTheLastLines(t *testing.T) {
	m := newManager(t, Options{})
	a, b := newFake(t, "a"), newFake(t, "b")
	r, _ := join(t, m, plaza, a)
	join(t, m, plaza, b)
	for i := range 3 {
		r.Chat(b.Client, fmt.Sprintf("line %d", i))
		a.next(wsproto.MessageChat)
	}
	ctx, err := m.ReportContext("/plaza", "a", "b")
	if err != nil {
		t.Fatal(err)
	}
	if ctx.TargetName != "name-b" || ctx.Instance != 1 || len(ctx.Chat) != 3 {
		t.Fatalf("context %+v", ctx)
	}
	if first := ctx.Chat[0]; first.Text != "line 0" || first.Key != "b" || first.At.IsZero() {
		t.Fatalf("oldest kept %+v", first)
	}
	r.Leave(b.Client)
	ctx, _ = m.ReportContext("/plaza", "a", "b")
	if ctx.TargetName != "name-b" {
		t.Fatalf("name after leaving %q", ctx.TargetName)
	}
	if _, err := m.ReportContext("/plaza", "nobody", "b"); !errors.Is(err, ErrNotInRoom) {
		t.Fatalf("reporter not in a room: %v", err)
	}
}

func TestChatMemoryIsBounded(t *testing.T) {
	r := &Room{}
	c := NewClient("k", "K", "", 0)
	now := time.Now()
	for i := range ChatMemory + 5 {
		r.remember(c, fmt.Sprintf("line %d", i), now)
	}
	if len(r.chatLog) != ChatMemory || r.chatLog[0].Text != "line 5" || r.chatLog[ChatMemory-1].Text != "line 24" {
		t.Fatalf("kept %d, first %q", len(r.chatLog), r.chatLog[0].Text)
	}
}
