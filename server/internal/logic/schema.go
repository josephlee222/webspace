// Package logic runs space logic: rules written as data (when this happens,
// if this holds, do these actions) that the room runs on the server.
//
// A space's logic lives in two files, split by who may see them:
//
//   - logic.json (public, named by space.json "logic"): the parts visitors'
//     apps draw and send input for: things, lights, zones, interactables,
//     panes and sounds.
//   - logic/rules.json (server only; wsd never serves logic/): variables,
//     timers, state machines and rules, plus read-only data files next to it.
//
// Load reads and checks both into a Program; NewEngine runs a Program for
// one room. docs/logic.md is the author's guide; docs/schemas has JSON
// Schema files for both formats.
package logic

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
)

// File formats.
const (
	PublicFormat = "webspace-logic/1"
	RulesFormat  = "webspace-rules/1"
	// RulesDir is the server-only folder inside a space.
	RulesDir = "logic"
	// RulesFile is the rules file inside RulesDir.
	RulesFile = "rules.json"
)

// Hard limits (docs/logic.md). Going over a load-time limit refuses the
// file; going over a run-time limit pauses that room's logic.
const (
	MaxFileBytes    = 256 << 10 // logic.json, rules.json and each data file
	MaxRules        = 500
	MaxActionsARule = 32   // counted with nested actions
	MaxActionsATick = 1000 // per room per tick
	MaxEmitDepth    = 8
	// Procs (0.4.0 R.11): named action lists a call runs with arguments.
	MaxProcs         = 64
	MaxProcArgs      = 8
	MaxCallDepth     = 4 // procs calling procs, counted from the first call
	MaxTimers        = 64
	MaxKeyedTimers   = 1024 // running keyed timers of a room, all names
	MinTimerSeconds  = 0.1
	MaxTimerSeconds  = 24 * 60 * 60
	MaxVarBytes      = 64 << 10 // all variables of a room, player variables included
	MaxTextBytes     = 1024
	MaxListItems     = 256 // items of a list, keys of a map
	MaxValueDepth    = 4   // lists and maps inside each other
	MaxDataFiles     = 8
	MaxDataItems     = 4096 // items per list or map in a data file
	MaxNamed         = 64   // things, lights, zones, ... of each kind
	MaxNodes         = 32   // scene nodes per thing or light
	MaxMachines      = 16
	MaxStates        = 32 // per machine
	MaxPaneData      = 32 // keys per pane data
	MaxPrompt        = 40 // characters of an interactable's prompt
	MaxInteractRange = 10.0
	DefaultRange     = 2.5
	DefaultKeepSecs  = 60.0
	MaxKeepSecs      = 600.0
	// Saved data (M14): stored values of one player in one space, and of
	// a space's room variables; players unseen this long are forgotten.
	MaxSavedPlayerBytes  = 8 << 10
	MaxSavedRoomBytes    = 256 << 10
	DefaultSavedKeepDays = 180
	MaxSavedKeepDays     = 3650
	// NPCs (M17).
	MaxNpcs         = 32
	DefaultNpcSpeed = 1.4 // walking
	MaxNpcSpeed     = 6.0
	MaxNpcSay       = 160 // bytes of a speech bubble
	MaxNotice       = 20.0
	NoticeGap       = 1.0
	// PoliteGap: a visitor this close ahead of a walking NPC stops it until
	// the way is clear.
	PoliteGap = 0.6
	// NpcHz is how often NPCs look around (polite stops, near and far,
	// following).
	NpcHz = 10
)

// NpcGestures are the gestures npc_gesture plays (the app's emotes).
var NpcGestures = []string{"wave", "sit", "clap", "cheer"}

// Public is logic.json.
type Public struct {
	Format        string                  `json:"format"`
	Things        map[string]Thing        `json:"things,omitempty"`
	Lights        map[string]Light        `json:"lights,omitempty"`
	Zones         map[string]Zone         `json:"zones,omitempty"`
	Interactables map[string]Interactable `json:"interactables,omitempty"`
	Panes         map[string]Pane         `json:"panes,omitempty"`
	Sounds        map[string]Sound        `json:"sounds,omitempty"`
	Portals       map[string]Portal       `json:"portals,omitempty"`
	Npcs          map[string]Npc          `json:"npcs,omitempty"`
	// Sets are prop sets (v0.3 M18): many copies of a few models.
	Sets map[string]Set `json:"sets,omitempty"`
	// Canvases are build canvases (0.4.0 M20-B): block grids visitors
	// edit; Palettes are colour lists canvases may share by name.
	Canvases map[string]Canvas   `json:"canvases,omitempty"`
	Palettes map[string][]string `json:"palettes,omitempty"`
	// Hud lists up to 3 stats shown as chips under the app's top bar.
	Hud []Hud `json:"hud,omitempty"`
	// MinApp refuses apps older than this version ("0.3.0") at join: a
	// game that needs sets or NPCs is not played half-drawn.
	MinApp string `json:"min_app,omitempty"`
	// Nav is where NPCs can walk: a graph object, or the path of a JSON
	// file under logic/ holding one (server only; voxspace "nav": "auto"
	// writes logic/nav.json). Without it NPCs walk in straight lines.
	Nav json.RawMessage `json:"nav,omitempty"`
}

// Npc is a character the room moves and voices (v0.3 M17, docs/npcs.md).
type Npc struct {
	Name string `json:"name,omitempty"` // over its head; default: the NPC's key
	// Avatar is a humanoid: "builtin:<id>" or a .vrm or .glb of the space.
	// Model is a creature instead: a .glb of the space with idle and walk
	// animations. Neither: the app's default avatar.
	Avatar string     `json:"avatar,omitempty"`
	Model  string     `json:"model,omitempty"`
	At     [3]float64 `json:"at"`
	Yaw    float64    `json:"yaw,omitempty"`   // degrees; 0 looks towards -Z
	Speed  float64    `json:"speed,omitempty"` // metres a second; default DefaultNpcSpeed
	// Visible is the starting state; default true.
	Visible *bool `json:"visible,omitempty"`
	// Prompt makes it something to interact with (rules: when interact,
	// target: the NPC's key) within Range of where it stands.
	Prompt string  `json:"prompt,omitempty"`
	Range  float64 `json:"range,omitempty"`
	// Notice fires npc.near when a visitor comes this close (metres), and
	// npc.far when they go NoticeGap farther; 0 = never.
	Notice float64 `json:"notice,omitempty"`
	// LookAtPlayers turns its head towards the nearest visitor (the app
	// does it; the room does not).
	LookAtPlayers bool `json:"look_at_players,omitempty"`
}

// NavGraph is a nav graph: points (metres) and links between them that
// are walkable in a straight line.
type NavGraph struct {
	Points [][3]float64 `json:"points"`
	Links  [][2]int     `json:"links"`
}

// Portal is a portal of the scene (an OMI_link node) that rules can close
// and open again (v0.3 M16). A closed portal is dimmed and takes nobody
// through; apps before protocol version 4 always see it open.
type Portal struct {
	Node   string `json:"node,omitempty"`   // the OMI_link node; default: the portal's name
	Active *bool  `json:"active,omitempty"` // starting state; default true
}

// NodeOf is the scene node a portal names.
func (p Portal) NodeOf(name string) string {
	if p.Node != "" {
		return p.Node
	}
	return name
}

// Thing is a group of scene nodes that logic can show, hide, move and
// animate together.
type Thing struct {
	Nodes   []string `json:"nodes"`
	Visible *bool    `json:"visible,omitempty"` // starting state; default true
}

// Light is a group of scene lights switched together.
type Light struct {
	Nodes  []string `json:"nodes"`
	On     *bool    `json:"on,omitempty"` // default true
	Color  string   `json:"color,omitempty"`
	Energy *float64 `json:"energy,omitempty"`
}

// Zone is a box ([min, max], metres). The room notices avatars entering and
// leaving it; apps never report zones.
type Zone struct {
	Box [2][3]float64 `json:"box"`
}

// Interactable is something visitors can press or tap. The room refuses a
// press from anyone farther than Range from At.
type Interactable struct {
	At     [3]float64 `json:"at"`
	Range  float64    `json:"range,omitempty"` // default DefaultRange
	Prompt string     `json:"prompt,omitempty"`
	Nodes  []string   `json:"nodes,omitempty"` // what can be tapped in the world
}

// Pane is a 2D surface: the document it shows (a "webspace-pane/1" file of
// the space, docs/panes.md) and how close a visitor walks before it opens
// as a sheet (Focus, metres; 0 = only on a tap). Panes start hidden unless
// Visible is true; rules show, hide and fill them.
type Pane struct {
	Document string  `json:"document,omitempty"`
	Focus    float64 `json:"focus,omitempty"`
	Visible  bool    `json:"visible,omitempty"`
	// Style is how apps show it: "" (a pane) or "dialogue" (v0.3 M17.11, a
	// conversation with Npc: its portrait and name head the sheet).
	Style string `json:"style,omitempty"`
	Npc   string `json:"npc,omitempty"`
}

// PaneStyles are the values of Pane.Style.
var PaneStyles = []string{"", "dialogue"}

// Sound is an audio file of the space. Confetti (0.4.0) bursts voxel
// confetti in the app of whoever hears it: a celebration sound.
type Sound struct {
	File     string  `json:"file"`
	Volume   float64 `json:"volume,omitempty"`
	Confetti bool    `json:"confetti,omitempty"`
}

// Rules is logic/rules.json.
type Rules struct {
	Format string `json:"format"`
	// Include names other rules files in logic/ (0.4.0 M22.15), merged in
	// first: a space made with pieces lists "pieces.json", the rules its
	// pieces bring, so the creator's own rules can answer their events.
	Include            []string          `json:"include,omitempty"`
	Vars               map[string]any    `json:"vars,omitempty"`
	PlayerVars         map[string]any    `json:"player_vars,omitempty"`
	Private            map[string]any    `json:"private,omitempty"`
	PrivatePlayerVars  map[string]any    `json:"private_player_vars,omitempty"`
	Data               map[string]string `json:"data,omitempty"`
	Timers             []string          `json:"timers,omitempty"`
	KeepPlayersSeconds *float64          `json:"keep_players_seconds,omitempty"`
	// Saved names the variables (room or player) kept between visits and
	// server restarts (v0.3 M14); SavedKeepDays forgets players unseen that
	// long; SavedRenames (old name -> new name) carries data across a rename.
	Saved         []string          `json:"saved,omitempty"`
	SavedKeepDays *float64          `json:"saved_keep_days,omitempty"`
	SavedRenames  map[string]string `json:"saved_renames,omitempty"`
	// TimeZone is where today() starts a new day: an IANA name like
	// "Asia/Singapore"; default UTC.
	TimeZone string             `json:"time_zone,omitempty"`
	Machines map[string]Machine `json:"machines,omitempty"`
	// Procs are named action lists; {"call": name, "args": {...}} runs one
	// with arg.<name> set (0.4.0 R.11).
	Procs map[string]Proc `json:"procs,omitempty"`
	Rules []Rule          `json:"rules,omitempty"`
}

// Proc is a named action list with arguments. Player marks one that uses
// the current player (player.*, player variables without "who"): it can be
// called only where there is one.
type Proc struct {
	Args   []string `json:"args,omitempty"`
	Player bool     `json:"player,omitempty"`
	Do     []Action `json:"do"`
}

// Machine is a named state machine.
type Machine struct {
	Initial string              `json:"initial"`
	States  map[string]StateDef `json:"states"`
}

// StateDef is one state: actions run when it is entered and left.
type StateDef struct {
	OnEnter []Action `json:"on_enter,omitempty"`
	OnExit  []Action `json:"on_exit,omitempty"`
}

// Rule is "when this happens, if this holds, do these actions". The filter
// fields that apply depend on When (docs/logic.md).
type Rule struct {
	When    string   `json:"when"`
	Target  string   `json:"target,omitempty"`  // interact
	Zone    string   `json:"zone,omitempty"`    // zone.enter, zone.exit
	Pane    string   `json:"pane,omitempty"`    // pane.button
	Button  string   `json:"button,omitempty"`  // pane.button
	Timer   string   `json:"timer,omitempty"`   // timer.done
	Machine string   `json:"machine,omitempty"` // state.enter, state.exit
	State   string   `json:"state,omitempty"`   // state.enter, state.exit
	Var     string   `json:"var,omitempty"`     // var.changed
	Name    string   `json:"name,omitempty"`    // emit
	Npc     string   `json:"npc,omitempty"`     // npc.arrived, npc.near, npc.far
	Canvas  string   `json:"canvas,omitempty"`  // canvas.changed
	If      string   `json:"if,omitempty"`
	Do      []Action `json:"do"`
}

// Action is one action object: exactly one verb key ("set", "goto", ...)
// plus that verb's parameters. compile.go checks it.
type Action map[string]json.RawMessage

// nameRE is what every name (variable, thing, timer, state, ...) must look
// like, so it can appear in expressions and file paths unchanged.
var nameRE = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]{0,31}$`)

// reserved names cannot be variables: they are expression roots or words.
var reserved = map[string]bool{
	"event": true, "player": true, "state": true, "room": true, "data": true, "timer": true, "arg": true,
	"true": true, "false": true, "null": true, "and": true, "or": true, "not": true,
}

// ParsePublic decodes logic.json. Unknown fields are refused so typos show.
func ParsePublic(data []byte) (*Public, error) {
	var p Public
	if err := strictJSON(data, &p); err != nil {
		return nil, err
	}
	if p.Format != PublicFormat {
		return nil, fmt.Errorf("format is %q, want %q", p.Format, PublicFormat)
	}
	return &p, nil
}

// ParseRules decodes logic/rules.json.
func ParseRules(data []byte) (*Rules, error) {
	var r Rules
	if err := strictJSON(data, &r); err != nil {
		return nil, err
	}
	if r.Format != RulesFormat {
		return nil, fmt.Errorf("format is %q, want %q", r.Format, RulesFormat)
	}
	return &r, nil
}

func strictJSON(data []byte, v any) error {
	if len(data) > MaxFileBytes {
		return fmt.Errorf("larger than %d bytes", MaxFileBytes)
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	dec.UseNumber()
	if err := dec.Decode(v); err != nil {
		var se *json.SyntaxError
		if errors.As(err, &se) {
			return fmt.Errorf("invalid JSON at byte %d: %v", se.Offset, err)
		}
		return fmt.Errorf("invalid JSON: %v", err)
	}
	if dec.More() {
		return errors.New("invalid JSON: data after the top-level object")
	}
	return nil
}
