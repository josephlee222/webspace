package logic

import (
	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// ThingState is how a thing looks now.
type ThingState struct {
	Visible bool `json:"visible"`
	// Pos is where the last move action sent it (scene units, relative to
	// where the scene puts it), over MoveSeconds; nil if it never moved.
	Pos         *[3]float64 `json:"pos,omitempty"`
	MoveSeconds float64     `json:"move_seconds,omitempty"`
	MoveStartMs int64       `json:"move_start_ms,omitempty"`
	// Anim is the playing animation ("" for none), started at AnimStartMs
	// on the room clock.
	Anim        string `json:"anim,omitempty"`
	Loop        bool   `json:"loop,omitempty"`
	AnimStartMs int64  `json:"anim_start_ms,omitempty"`
}

// LightState is a light group's switch, colour and energy.
type LightState struct {
	On     bool     `json:"on"`
	Color  string   `json:"color,omitempty"`  // "" = as in the scene
	Energy *float64 `json:"energy,omitempty"` // nil = as in the scene
}

// PortalState is whether a portal takes people through.
type PortalState struct {
	Active bool `json:"active"`
}

// TimerState is a timer's end on the room clock.
type TimerState struct {
	Running bool  `json:"running"`
	EndMs   int64 `json:"end_ms,omitempty"`
}

// PaneState is whether a pane shows and the data its document binds to.
type PaneState struct {
	Visible bool                  `json:"visible"`
	Data    map[string]expr.Value `json:"data,omitempty"`
}

// Changes is logic state for apps: everything (Full) or what changed since
// the last TakeChanges. Private variables never appear in it.
type Changes struct {
	Vars    map[string]expr.Value            `json:"vars,omitempty"`
	Players map[uint32]map[string]expr.Value `json:"players,omitempty"`
	Gone    []uint32                         `json:"gone,omitempty"` // players whose variables to forget
	States  map[string]string                `json:"states,omitempty"`
	Timers  map[string]TimerState            `json:"timers,omitempty"`
	Things  map[string]ThingState            `json:"things,omitempty"`
	Lights  map[string]LightState            `json:"lights,omitempty"`
	Panes   map[string]PaneState             `json:"panes,omitempty"`
	Portals map[string]PortalState           `json:"portals,omitempty"`
	Npcs    map[string]NpcState              `json:"npcs,omitempty"`
	// Sets: the items that changed by index (all of them in a full state).
	Sets map[string]map[int]SetItem `json:"sets,omitempty"`
	// Personal panes, by the one player who sees each.
	Personal map[uint32]map[string]PaneState `json:"personal,omitempty"`
	// Canvases whose cells or settings changed (all in a full state);
	// Cells is nil when only the settings did. Edits go separately
	// (Engine.TakeCanvasBatches).
	Canvases map[string]CanvasState `json:"canvases,omitempty"`
}

// Empty reports whether nothing changed.
func (c *Changes) Empty() bool {
	return c == nil || len(c.Vars)+len(c.Players)+len(c.Gone)+len(c.States)+len(c.Timers)+len(c.Things)+
		len(c.Lights)+len(c.Panes)+len(c.Portals)+len(c.Npcs)+len(c.Sets)+len(c.Personal)+len(c.Canvases) == 0
}

// Effect is a one-off happening sent to one player (To) or everyone (To 0).
type Effect struct {
	Kind string `json:"kind"` // toast, chat, sound, teleport, portal
	To   uint32 `json:"to,omitempty"`
	Text string `json:"text,omitempty"` // toast, chat, portal title
	Name string `json:"name,omitempty"` // sound, teleport spawn
	URL  string `json:"url,omitempty"`  // portal
}

// dirty tracks what changed since the last TakeChanges.
type dirty struct {
	vars     map[int]bool
	players  map[uint32]map[int]bool
	gone     []uint32
	states   map[int]bool
	timers   map[int]bool
	things   map[string]bool
	lights   map[string]bool
	panes    map[string]bool
	portals  map[string]bool
	npcs     map[string]bool
	sets     map[string]map[int]bool
	personal map[uint32]map[string]bool
	// canvases: settings or cells changed; canvasCells: cells too.
	canvases    map[string]bool
	canvasCells map[string]bool
}

func newDirty() dirty {
	return dirty{vars: map[int]bool{}, players: map[uint32]map[int]bool{}, states: map[int]bool{},
		timers: map[int]bool{}, things: map[string]bool{}, lights: map[string]bool{}, panes: map[string]bool{},
		portals: map[string]bool{}, npcs: map[string]bool{}, sets: map[string]map[int]bool{}, personal: map[uint32]map[string]bool{},
		canvases: map[string]bool{}, canvasCells: map[string]bool{}}
}

func (d *dirty) player(id uint32, i int) {
	m := d.players[id]
	if m == nil {
		m = map[int]bool{}
		d.players[id] = m
	}
	m[i] = true
}

func (d *dirty) pane(id uint32, name string) {
	m := d.personal[id]
	if m == nil {
		m = map[string]bool{}
		d.personal[id] = m
	}
	m[name] = true
}
