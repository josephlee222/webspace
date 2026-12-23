package logic

import (
	"fmt"
	"math"
	"path"
	"strconv"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// Prop sets (docs/games.md): many copies of a few small models at fixed
// points, such as a field of plots. Each item shows one of the set's models
// (or none) and may carry a floating label; rules change an item with
// set_item, and pressing an item fires interact with the set's name as target
// and event.index. Apps draw each model once for all its items (a MultiMesh),
// so a set of 256 items costs a few draw calls.
const (
	MaxAllItems   = 1024
	MaxSetModelMB = 1 // each model file
	// MaxSetModelTriangles: a model is drawn once for every item.
	MaxSetModelTriangles = 1500
)

// Set is a prop set in logic.json.
type Set struct {
	// Positions lists every item's point, or Grid lays them out.
	Positions [][3]float64 `json:"positions,omitempty"`
	Grid      *SetGrid     `json:"grid,omitempty"`
	// Yaw turns every item's model (degrees; 0 looks towards -Z).
	Yaw float64 `json:"yaw,omitempty"`
	// Models are the set's looks: name -> a .glb file of the space.
	Models map[string]string `json:"models"`
	// Initial is the model every item starts with ("" none), Labels the
	// labels they start with (by index).
	Initial string   `json:"initial,omitempty"`
	Labels  []string `json:"labels,omitempty"`
	// Prompts makes items with that model something to press: model name
	// -> the Interact prompt. Items showing other models (or none) are not.
	Prompts map[string]string `json:"prompts,omitempty"`
	Range   float64           `json:"range,omitempty"` // default contract.DefaultInteractRange
	// Touch makes items something to walk into: when a visitor comes this
	// close (metres, along the ground) to an item that shows a model, the
	// room fires touch with event.index.
	Touch float64 `json:"touch,omitempty"`
	// Spin shows its items turning and bobbing, as something to pick up. Apps
	// draw it; the room doesn't use it.
	Spin bool `json:"spin,omitempty"`
}

// SetGrid lays out Columns x Rows items from At: columns go along +X and
// rows along +Z, Step metres apart ([x, z]). Item i is in row i / Columns.
type SetGrid struct {
	At      [3]float64 `json:"at"`
	Columns int        `json:"columns"`
	Rows    int        `json:"rows"`
	Step    [2]float64 `json:"step"`
}

// Points is where each item stands.
func (s *Set) Points() [][3]float64 {
	if s.Grid == nil {
		return s.Positions
	}
	g := s.Grid
	out := make([][3]float64, 0, g.Columns*g.Rows)
	for r := 0; r < g.Rows; r++ {
		for c := 0; c < g.Columns; c++ {
			out = append(out, [3]float64{g.At[0] + float64(c)*g.Step[0], g.At[1], g.At[2] + float64(r)*g.Step[1]})
		}
	}
	return out
}

// SetItem is what one item shows now.
type SetItem struct {
	Model string `json:"model,omitempty"`
	Label string `json:"label,omitempty"`
}

// Hud is one stat chip: an icon, a label and either a binding the app fills
// like a pane's (me.x, vars.x, state.x) or a timer it counts down (0.4.0). If
// (0.4.0) is a condition like a pane block's: the chip shows only while it
// holds. Apps before 0.4.0 show every chip with a value, the first three, and
// skip timer chips.
type Hud struct {
	Icon  string `json:"icon"`
	Label string `json:"label"`
	Value string `json:"value,omitempty"`
	Timer string `json:"timer,omitempty"`
	If    string `json:"if,omitempty"`
}

func checkSets(p *Public, file string, ps *problems) {
	if len(p.Sets) > contract.MaxSets {
		ps.addf("%s: more than %d sets", file, contract.MaxSets)
	}
	total := 0
	for _, n := range sortedKeys(p.Sets) {
		label := file + ": sets." + n
		s := p.Sets[n]
		checkName(ps, label, n)
		if _, clash := p.Interactables[n]; clash {
			ps.addf("%s: an interactable has the same name (interact targets must differ)", label)
		}
		if _, clash := p.Npcs[n]; clash {
			ps.addf("%s: an NPC has the same name (interact targets must differ)", label)
		}
		switch {
		case s.Grid != nil && len(s.Positions) > 0:
			ps.addf("%s: give positions or grid, not both", label)
		case s.Grid != nil:
			g := s.Grid
			if g.Columns < 1 || g.Rows < 1 || g.Columns*g.Rows > contract.MaxSetItems {
				ps.addf("%s.grid: columns and rows must be at least 1, %d items at most", label, contract.MaxSetItems)
			}
			if !finite(g.At[0], g.At[1], g.At[2], g.Step[0], g.Step[1]) {
				ps.addf("%s.grid: at and step must be numbers", label)
			}
		case len(s.Positions) == 0:
			ps.addf("%s: needs positions or a grid", label)
		case len(s.Positions) > contract.MaxSetItems:
			ps.addf("%s: more than %d positions", label, contract.MaxSetItems)
		}
		for i, pt := range s.Positions {
			if !finite(pt[0], pt[1], pt[2]) {
				ps.addf("%s.positions[%d] must be numbers", label, i)
			}
		}
		items := len(s.Points())
		total += items
		if !finite(s.Yaw, s.Range) || s.Range < 0 || s.Range > contract.MaxInteractRange {
			ps.addf("%s: yaw must be a number and range 0 to %g m", label, contract.MaxInteractRange)
		}
		if !finite(s.Touch) || s.Touch < 0 || s.Touch > contract.MaxSetTouch {
			ps.addf("%s.touch must be 0 to %g m", label, contract.MaxSetTouch)
		}
		if len(s.Models) == 0 || len(s.Models) > contract.MaxSetModels {
			ps.addf("%s.models must name 1 to %d models", label, contract.MaxSetModels)
		}
		for _, m := range sortedKeys(s.Models) {
			checkName(ps, label+".models", m)
			ref := s.Models[m]
			checkRelative(ps, label+".models."+m, ref)
			if strings.ToLower(path.Ext(ref)) != ".glb" {
				ps.addf("%s.models.%s %q must be a .glb file", label, m, ref)
			}
		}
		if _, ok := s.Models[s.Initial]; s.Initial != "" && !ok {
			ps.addf("%s.initial %q is not one of its models", label, s.Initial)
		}
		for _, m := range sortedKeys(s.Prompts) {
			if _, ok := s.Models[m]; !ok {
				ps.addf("%s.prompts.%s is not one of its models", label, m)
			}
			if pr := s.Prompts[m]; pr == "" || len([]rune(pr)) > contract.MaxPromptLen {
				ps.addf("%s.prompts.%s must be 1 to %d characters", label, m, contract.MaxPromptLen)
			}
		}
		if len(s.Labels) > items {
			ps.addf("%s.labels lists more labels than it has items (%d)", label, items)
		}
		for i, l := range s.Labels {
			if len([]rune(l)) > contract.MaxSetLabel {
				ps.addf("%s.labels[%d] is longer than %d characters", label, i, contract.MaxSetLabel)
			}
		}
	}
	if total > MaxAllItems {
		ps.addf("%s: sets have %d items in all, at most %d", file, total, MaxAllItems)
	}
}

func checkHud(p *Public, file string, ps *problems) {
	if len(p.Hud) > contract.MaxHud {
		ps.addf("%s: hud lists more than %d stats", file, contract.MaxHud)
	}
	for i, h := range p.Hud {
		label := fmt.Sprintf("%s: hud[%d]", file, i)
		if !paneIconRE.MatchString(h.Icon) {
			ps.addf("%s.icon must be an icon name such as coins", label)
		}
		if h.Label == "" || len([]rune(h.Label)) > contract.MaxHudLabel {
			ps.addf("%s.label must be 1 to %d characters", label, contract.MaxHudLabel)
		}
		switch {
		case h.Value != "" && h.Timer != "":
			ps.addf("%s has both value and timer: a chip shows one", label)
		case h.Timer != "":
			if !nameRE.MatchString(h.Timer) {
				ps.addf("%s.timer must be a timer's name", label)
			}
		case !hudBinding(h.Value):
			ps.addf("%s.value must be a binding such as me.coins (me.x, vars.x or state.x)", label)
		}
		if h.If != "" && !hudBinding(strings.TrimPrefix(h.If, "!")) {
			ps.addf("%s.if must be a binding such as vars.building, or !vars.building", label)
		}
	}
}

// hudBinding: what a chip may read, me.x, vars.x or state.x (no data or
// input: a chip has no pane document).
func hudBinding(s string) bool {
	return paneBindingRE.MatchString(s) && !strings.HasPrefix(s, "data.") && !strings.HasPrefix(s, "input.")
}

// checkHudTimers: a timer chip names a timer of rules.json.
func (p *Program) checkHudTimers(file string, ps *problems) {
	for i, h := range p.Public.Hud {
		if _, ok := p.timerIndex[h.Timer]; h.Timer != "" && nameRE.MatchString(h.Timer) && !ok {
			ps.addf("%s: hud[%d].timer %q is not a timer in rules.json", file, i, h.Timer)
		}
	}
}

// initSets gives every item its starting look.
func (e *Engine) initSets() {
	for n, s := range e.p.Public.Sets {
		items := make([]SetItem, len(s.Points()))
		for i := range items {
			items[i].Model = s.Initial
			if i < len(s.Labels) {
				items[i].Label = s.Labels[i]
			}
		}
		e.sets[n] = items
	}
}

// setItem finds an interact target in a set: where the item stands and
// its range, when it shows a model with a prompt.
func (e *Engine) setItem(target string, index int) ([3]float64, float64, bool) {
	s, ok := e.p.Public.Sets[target]
	items := e.sets[target]
	if !ok || index < 0 || index >= len(items) {
		return [3]float64{}, 0, false
	}
	if s.Prompts[items[index].Model] == "" {
		return [3]float64{}, 0, false
	}
	return s.Points()[index], s.Range, true
}

func (e *Engine) markItem(set string, i int) {
	m := e.d.sets[set]
	if m == nil {
		m = map[int]bool{}
		e.d.sets[set] = m
	}
	m[i] = true
}

// doSetItem runs set_item: {"set_item": "plots", "index": ..., "model":
// ..., "label": ...}; model "" shows nothing, left out keeps it.
func (s *scope) doSetItem(a *action) error {
	e := s.e
	items := e.sets[a.name]
	n, err := s.num(a.key, -1)
	if err != nil {
		return err
	}
	i := int(n)
	if n != math.Trunc(n) || i < 0 || i >= len(items) {
		return fmt.Errorf("set_item %s: index %v is not 0 to %d", a.name, n, len(items)-1)
	}
	it := items[i]
	if a.val != nil {
		v, err := a.val.Eval(s)
		if err != nil {
			return err
		}
		m, ok := v.Text()
		if !ok && v.Kind() != expr.Null {
			return fmt.Errorf("set_item model: %q gave a %s, need a model name", a.val.Source(), v.Kind())
		}
		if _, known := e.p.Public.Sets[a.name].Models[m]; m != "" && !known {
			return fmt.Errorf("set_item %s: %q is not one of its models", a.name, m)
		}
		it.Model = m
	}
	if a.tmpl != nil {
		l, err := a.tmpl.Render(s)
		if err != nil {
			return err
		}
		if r := []rune(l); len(r) > contract.MaxSetLabel {
			l = string(r[:contract.MaxSetLabel])
		}
		it.Label = l
	}
	if it != items[i] {
		old := items[i]
		items[i] = it
		if err := e.saveSet(a.name); err != nil {
			items[i] = old
			return err
		}
		e.markItem(a.name, i)
		e.untouch(a.name, i)
	}
	return nil
}

// startItem is what item i of set n shows before any rule changes it.
func (e *Engine) startItem(n string, i int) SetItem {
	s := e.p.Public.Sets[n]
	it := SetItem{Model: s.Initial}
	if i < len(s.Labels) {
		it.Label = s.Labels[i]
	}
	return it
}

// saveSet records a saved set's items that differ from their start
// (rules.json "saved" may name a set). An error (a limit) refuses the change.
func (e *Engine) saveSet(n string) error {
	if !e.p.setSaved[n] || e.opts.Saved == nil {
		return nil
	}
	m := map[string]expr.Value{}
	for i, it := range e.sets[n] {
		if it != e.startItem(n, i) {
			m[strconv.Itoa(i)] = expr.MapValue(map[string]expr.Value{
				"model": expr.TextValue(it.Model), "label": expr.TextValue(it.Label)})
		}
	}
	return e.opts.Saved.SetRoom(SavedSetName(n), expr.MapValue(m))
}

// loadSetItems puts a saved set's stored items in place (at room start, or
// when another room of the space changed them); a stored model the set no
// longer has shows nothing.
func (e *Engine) loadSetItems(n string, v expr.Value) {
	items, ok := e.sets[n]
	stored, isMap := v.Map()
	if !ok || !e.p.setSaved[n] || !isMap {
		return
	}
	models := e.p.Public.Sets[n].Models
	for i := range items {
		it := e.startItem(n, i)
		if x, ok := stored[strconv.Itoa(i)].Map(); ok {
			it.Model, _ = x["model"].Text()
			it.Label, _ = x["label"].Text()
			if _, known := models[it.Model]; !known {
				it.Model = ""
			}
			if r := []rune(it.Label); len(r) > contract.MaxSetLabel {
				it.Label = string(r[:contract.MaxSetLabel])
			}
		}
		if it != items[i] {
			items[i] = it
			e.markItem(n, i)
			e.untouch(n, i)
		}
	}
}

// fnSetModel is set_model('plots', 3): the model an item shows ("" none).
func fnSetModel(env expr.Env, a []expr.Value) (expr.Value, error) {
	e := env.(*scope).e
	name, _ := a[0].Text()
	n, ok := a[1].Num()
	items, known := e.sets[name]
	if !known || !ok || n < 0 || int(n) >= len(items) {
		return expr.Value{}, fmt.Errorf("set_model(%q, %v): no such item", name, n)
	}
	return expr.TextValue(items[int(n)].Model), nil
}
