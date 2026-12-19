package saved

import (
	"encoding/json"
	"time"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
	"github.com/josephlee222/webspace/server/internal/store"
)

// ScriptPath is the space path wsd logic test keeps saved data under.
const ScriptPath = "/test"

// NewScriptStore gives wsd logic test saved data in memory, on the
// script's wall clock: restarts keep it, like the server's file.
func NewScriptStore(wall func() time.Time) logic.ScriptStore {
	s := &scriptStore{mem: store.NewMemory(), wall: wall}
	s.reg = s.newRegistry()
	return s
}

type scriptStore struct {
	mem  *store.Memory
	wall func() time.Time
	reg  *Registry
}

// noClose is a store a Registry cannot close (it outlives restarts).
type noClose struct{ store.Store }

func (noClose) Close() error { return nil }

func (s *scriptStore) newRegistry() *Registry {
	return New(Config{Path: "script", NoLoop: true, Now: s.wall,
		Open: func() (store.Store, error) { return noClose{s.mem}, nil }})
}

func (s *scriptStore) Attach(p *logic.Program) (logic.Saved, error) {
	l, err := s.reg.Attach(ScriptPath, p)
	if err != nil || l == nil {
		return nil, err
	}
	return l, nil
}

func (s *scriptStore) Detach(l logic.Saved) {
	if link, ok := l.(*Link); ok {
		link.Close()
	}
}

func (s *scriptStore) Restart() error {
	err := s.reg.Close()
	s.reg = s.newRegistry()
	return err
}

func (s *scriptStore) Read(key, name string) (expr.Value, bool, error) {
	if err := s.reg.Flush(); err != nil {
		return expr.Value{}, false, err
	}
	if key == "" {
		raw, err := s.mem.Get(roomKey(ScriptPath, name))
		if err != nil || raw == nil {
			return expr.Value{}, false, err
		}
		v, err := Decode(raw)
		return v, err == nil, err
	}
	raw, err := s.mem.Get(playerKey(ScriptPath, logic.KeyID(key)))
	if err != nil || raw == nil {
		return expr.Value{}, false, err
	}
	var doc PlayerDoc
	if err := json.Unmarshal(raw, &doc); err != nil {
		return expr.Value{}, false, err
	}
	vr, ok := doc.Vars[name]
	if !ok {
		return expr.Value{}, false, nil
	}
	v, err := Decode(vr)
	return v, err == nil, err
}
