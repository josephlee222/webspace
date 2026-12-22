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

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
	protogo "github.com/josephlee222/webspace/server/proto"
	"github.com/josephlee222/webspace/server/proto/wsproto"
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
//	   {"press": "plot", "button": "plant", "values": ["carrot", "tomato"]},
//	   {"build": "bench", "blocks": 40, "per_second": 8, "colours": [1, 2]}]}
type playScript struct {
	Format string                  `json:"format"`
	Note   string                  `json:"note,omitempty"` // for people; bots ignore it
	Start  *[3]float64             `json:"start"`
	Places map[string][][3]float64 `json:"places"`
	Steps  []playStep              `json:"steps"`
	// stands: where the space's canvases stand (fetchCanvases), so a
	// build step skips a canvas out of reach; nil builds anywhere allowed.
	stands map[string]logic.Canvas
}

// builds reports whether the script has a build step.
func (s *playScript) builds() bool {
	for _, st := range s.Steps {
		if st.Build != "" {
			return true
		}
	}
	return false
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
	// Build places Blocks blocks on a canvas (0.4.0), PerSecond a second,
	// in random cells with a colour from Colours (default 1); Erase is the
	// share of edits that take a block away instead. "*" builds on a
	// canvas the room lets this bot build on (its own first). Skipped when
	// the bot may not build there; the bot must stand within the canvas's
	// range (a go step first).
	Build     string  `json:"build,omitempty"`
	Blocks    int     `json:"blocks,omitempty"`
	PerSecond float64 `json:"per_second,omitempty"`
	Colours   []int   `json:"colours,omitempty"`
	Erase     float64 `json:"erase,omitempty"`
}

const (
	playFormat   = "webspace-bots/1"
	maxPlaySteps = 256
	walkSpeed    = 1.6
	runSpeed     = 4.5
	// Build steps: a bot places at most maxBuildPerSecond blocks a second.
	maxBuildPerSecond = 600
	maxBuildBlocks    = 100_000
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
		for _, set := range []bool{st.Go != "", st.Interact != "", st.Press != "", st.Wait != nil, st.Build != ""} {
			if set {
				kinds++
			}
		}
		if kinds != 1 {
			return fmt.Errorf("step %d: want exactly one of go, interact, press, wait, build", i+1)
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
		case st.Build != "":
			if st.Blocks < 1 || st.Blocks > maxBuildBlocks || st.PerSecond <= 0 || st.PerSecond > maxBuildPerSecond {
				return fmt.Errorf("step %d: build needs blocks (1 to %d) and per_second (over 0, at most %d)", i+1,
					maxBuildBlocks, maxBuildPerSecond)
			}
			for _, c := range st.Colours {
				if c < 1 || c > 255 {
					return fmt.Errorf("step %d: colours are 1 to 255", i+1)
				}
			}
			if st.Erase < 0 || st.Erase > 1 {
				return fmt.Errorf("step %d: erase is a share, 0 to 1", i+1)
			}
			takesTime = true
		case st.Press != "":
			if st.Button == "" {
				return fmt.Errorf("step %d: press needs a button", i+1)
			}
			for _, v := range st.Values {
				if len(v) > contract.MaxPaneValue {
					return fmt.Errorf("step %d: value %q is longer than %d bytes", i+1, v[:16], contract.MaxPaneValue)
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

	// A build step: the canvas, blocks still to place, a fraction of a
	// block carried to the next tick, and the Build sequence number.
	canvas string
	left   int
	carry  float64
	seq    uint32

	mu       sync.Mutex
	panes    map[string]bool       // panes shown to this bot, from LogicState
	canvases map[string]canvasInfo // canvases, from LogicState
	loops    int64                 // times the bot finished the script
	skips    int64                 // presses and builds skipped (pane hidden, may not build)
	edits    int64                 // blocks placed or erased
}

// canvasInfo is what a bot knows of a canvas.
type canvasInfo struct {
	size     [3]int
	canBuild bool
	mine     bool
}

func newPlayer(s *playScript) *player {
	return &player{s: s, panes: map[string]bool{}, canvases: map[string]canvasInfo{}}
}

// readPanes keeps which panes the room shows this bot, and its canvases.
func (p *player) readPanes(st protogo.LogicState) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if st.Full {
		clear(p.panes)
		clear(p.canvases)
	}
	for _, pn := range st.Panes {
		p.panes[pn.Name] = pn.Visible
	}
	for _, c := range st.Canvases {
		p.canvases[c.Name] = canvasInfo{size: [3]int{int(c.Size[0]), int(c.Size[1]), int(c.Size[2])},
			canBuild: c.CanBuild, mine: c.Mine}
	}
}

// buildTarget is the canvas a build step uses from pos: name if this bot
// may build there, or for "*" one it may build on (its own first, then by
// name); either within reach when the script knows where canvases stand.
func (p *player) buildTarget(name string, pos [3]float64) (string, canvasInfo, bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	usable := func(n string, c canvasInfo) bool {
		if !c.canBuild {
			return false
		}
		cv, known := p.s.stands[n]
		return !known || cv.InReach(pos, 0)
	}
	if name != "*" {
		c, ok := p.canvases[name]
		return name, c, ok && usable(name, c)
	}
	best, found := "", false
	for n, c := range p.canvases {
		if !usable(n, c) {
			continue
		}
		if !found || (c.mine && !p.canvases[best].mine) || (c.mine == p.canvases[best].mine && n < best) {
			best, found = n, true
		}
	}
	return best, p.canvases[best], found
}

func (p *player) shown(pane string) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.panes[pane]
}

func (p *player) stats() (loops, skips, edits int64) {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.loops, p.skips, p.edits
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
		case st.Build != "":
			if !p.busy {
				name, c, ok := p.buildTarget(st.Build, pos)
				if !ok || c.size[0]*c.size[1]*c.size[2] == 0 {
					p.next()
					p.mu.Lock()
					p.skips++
					p.mu.Unlock()
					continue
				}
				p.canvas, p.left, p.carry, p.busy = name, st.Blocks, 0, true
			}
			in := p.buildTick(st, dt, rng)
			if p.left == 0 {
				p.next()
			}
			return pos, [3]float64{}, in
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

// buildTick places this tick's share of a build step's blocks: one Build
// message of up to contract.MaxBuildEdits edits, or nil when none are due yet.
func (p *player) buildTick(st *playStep, dt float64, rng *mrand.Rand) *protogo.LogicInput {
	p.mu.Lock()
	c := p.canvases[p.canvas]
	p.mu.Unlock()
	p.carry += st.PerSecond * dt
	n := min(int(p.carry), p.left, contract.MaxBuildEdits)
	if n == 0 {
		return nil
	}
	p.carry -= float64(n)
	p.left -= n
	cells := c.size[0] * c.size[1] * c.size[2]
	edits := make([]logic.Edit, n)
	for i := range edits {
		at := rng.IntN(cells)
		colour := 1
		if len(st.Colours) > 0 {
			colour = st.Colours[rng.IntN(len(st.Colours))]
		}
		if rng.Float64() < st.Erase {
			colour = 0
		}
		edits[i] = logic.Edit{Index: uint16(at), Colour: uint8(colour)}
	}
	p.seq++
	p.mu.Lock()
	p.edits += int64(n)
	p.mu.Unlock()
	return &protogo.LogicInput{Kind: wsproto.LogicInputKindBuild, Target: p.canvas, Seq: p.seq, Edits: logic.EncodeEdits(edits)}
}
