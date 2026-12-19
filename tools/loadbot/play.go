package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	mrand "math/rand/v2"
	"os"
	"sync"

	protogo "github.com/josephlee222/webspace/proto/go"
	"github.com/josephlee222/webspace/proto/go/wsproto"
)

// A bots script (-play FILE, format "webspace-bots/1") says what each bot
// does, over and over: walk to one of a named place's points, press an
// interactable (with the index of the point it walked to, for prop sets),
// press a pane button, wait. It knows nothing about any one game, so any
// space can ship its own (samples/farm/logic/bots.json).
//
//	{"format": "webspace-bots/1",
//	 "start": [0, 0, 26],
//	 "places": {"plots": [[-19, 0, -6.5], ...], "stall": [[3, 0, 8]]},
//	 "steps": [
//	   {"go": "plots"},
//	   {"interact": "plots", "index": true},
//	   {"wait": [0.5, 1.5]},
//	   {"press": "plot", "button": "plant", "values": ["carrot", "tomato"]}]}
type playScript struct {
	Format string                  `json:"format"`
	Note   string                  `json:"note,omitempty"` // for people; bots ignore it
	Start  *[3]float64             `json:"start"`
	Places map[string][][3]float64 `json:"places"`
	Steps  []playStep              `json:"steps"`
}

type playStep struct {
	Go       string    `json:"go,omitempty"`       // walk to a random point of this place
	Run      bool      `json:"run,omitempty"`      // run there (4.5 m/s) instead of walking
	Interact string    `json:"interact,omitempty"` // press this interactable or prop set
	Index    bool      `json:"index,omitempty"`    // with the index of the point the last go picked
	Press    string    `json:"press,omitempty"`    // press a button of this pane, if it is shown
	Button   string    `json:"button,omitempty"`
	Values   []string  `json:"values,omitempty"` // the button's value, one at random
	Wait     []float64 `json:"wait,omitempty"`   // seconds: [s] or [min, max]
}

const (
	playFormat   = "webspace-bots/1"
	maxPlaySteps = 256
	walkSpeed    = 1.6
	runSpeed     = 4.5
)

func loadPlay(path string) (*playScript, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var s playScript
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields() // a misspelt step key is an error, not a step that does nothing
	if err := dec.Decode(&s); err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	if err := s.check(); err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	return &s, nil
}

func (s *playScript) check() error {
	if s.Format != playFormat {
		return fmt.Errorf("format is %q, want %q", s.Format, playFormat)
	}
	if len(s.Steps) == 0 || len(s.Steps) > maxPlaySteps {
		return fmt.Errorf("want 1 to %d steps, got %d", maxPlaySteps, len(s.Steps))
	}
	for name, pts := range s.Places {
		if len(pts) == 0 {
			return fmt.Errorf("place %q has no points", name)
		}
	}
	picked, takesTime := false, false
	for i, st := range s.Steps {
		kinds := 0
		for _, set := range []bool{st.Go != "", st.Interact != "", st.Press != "", st.Wait != nil} {
			if set {
				kinds++
			}
		}
		if kinds != 1 {
			return fmt.Errorf("step %d: want exactly one of go, interact, press, wait", i+1)
		}
		switch {
		case st.Go != "":
			if _, ok := s.Places[st.Go]; !ok {
				return fmt.Errorf("step %d: no place %q", i+1, st.Go)
			}
			picked, takesTime = true, true
		case st.Interact != "":
			if st.Index && !picked {
				return fmt.Errorf("step %d: index needs a go step before it", i+1)
			}
		case st.Press != "":
			if st.Button == "" {
				return fmt.Errorf("step %d: press needs a button", i+1)
			}
			for _, v := range st.Values {
				if len(v) > 64 {
					return fmt.Errorf("step %d: value %q is longer than 64 bytes", i+1, v[:16])
				}
			}
		default:
			if len(st.Wait) < 1 || len(st.Wait) > 2 || st.Wait[0] < 0 || (len(st.Wait) == 2 && st.Wait[1] < st.Wait[0]) {
				return fmt.Errorf("step %d: wait is [seconds] or [min, max]", i+1)
			}
			takesTime = takesTime || st.Wait[0] > 0
		}
	}
	if !takesTime {
		return errors.New("no step takes time (go, or a wait over 0 s): bots would press every tick")
	}
	return nil
}

// player runs a script for one bot.
type player struct {
	s     *playScript
	step  int
	pick  int        // index of the point the last go step picked
	to    [3]float64 // where a go step walks
	speed float64
	wait  float64 // seconds left of a wait step
	busy  bool    // the current step has started

	mu    sync.Mutex
	panes map[string]bool // panes shown to this bot, from LogicState
	loops int64           // times the bot finished the script
	skips int64           // presses skipped because the pane was hidden
}

func newPlayer(s *playScript) *player {
	return &player{s: s, panes: map[string]bool{}}
}

// readPanes keeps which panes the room shows this bot.
func (p *player) readPanes(st protogo.LogicState) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if st.Full {
		clear(p.panes)
	}
	for _, pn := range st.Panes {
		p.panes[pn.Name] = pn.Visible
	}
}

func (p *player) shown(pane string) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.panes[pane]
}

func (p *player) stats() (loops, skips int64) {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.loops, p.skips
}

func (p *player) next() {
	p.busy = false
	if p.step++; p.step >= len(p.s.Steps) {
		p.step = 0
		p.mu.Lock()
		p.loops++
		p.mu.Unlock()
	}
}

// tick runs the script for dt seconds from pos: the bot's new position and
// velocity, and a logic input to send (or nil). Steps that take no time run
// in the same tick, up to one round of the script.
func (p *player) tick(dt float64, pos [3]float64, rng *mrand.Rand) ([3]float64, [3]float64, *protogo.LogicInput) {
	for range len(p.s.Steps) {
		st := &p.s.Steps[p.step]
		switch {
		case st.Go != "":
			if !p.busy {
				pts := p.s.Places[st.Go]
				p.pick = rng.IntN(len(pts))
				p.to, p.speed, p.busy = pts[p.pick], walkSpeed, true
				if st.Run {
					p.speed = runSpeed
				}
			}
			dx, dy, dz := p.to[0]-pos[0], p.to[1]-pos[1], p.to[2]-pos[2]
			d := math.Sqrt(dx*dx + dy*dy + dz*dz)
			if d > p.speed*dt {
				vel := [3]float64{dx / d * p.speed, dy / d * p.speed, dz / d * p.speed}
				return [3]float64{pos[0] + vel[0]*dt, pos[1] + vel[1]*dt, pos[2] + vel[2]*dt}, vel, nil
			}
			pos = p.to
			p.next()
		case st.Wait != nil:
			if !p.busy {
				p.wait, p.busy = st.Wait[0], true
				if len(st.Wait) == 2 {
					p.wait += rng.Float64() * (st.Wait[1] - st.Wait[0])
				}
			}
			if p.wait -= dt; p.wait > 0 {
				return pos, [3]float64{}, nil
			}
			p.next()
		case st.Interact != "":
			in := &protogo.LogicInput{Kind: wsproto.LogicInputKindInteract, Target: st.Interact}
			if st.Index {
				in.HasIndex, in.Index = true, uint32(p.pick)
			}
			p.next()
			return pos, [3]float64{}, in
		default:
			p.next()
			if !p.shown(st.Press) {
				p.mu.Lock()
				p.skips++
				p.mu.Unlock()
				continue
			}
			in := &protogo.LogicInput{Kind: wsproto.LogicInputKindPaneButton, Target: st.Press, Button: st.Button}
			if len(st.Values) > 0 {
				in.Value = st.Values[rng.IntN(len(st.Values))]
			}
			return pos, [3]float64{}, in
		}
	}
	return pos, [3]float64{}, nil // one round of the script a tick at most
}
