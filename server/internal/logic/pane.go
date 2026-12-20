package logic

import (
	"bytes"
	"encoding/json"
	"fmt"
	"math"
	"regexp"
	"strings"
)

// Pane documents ("webspace-pane/1", v0.2 M11.1) are what a pane shows.
// Apps download and draw them (client core/pane.cpp parses them); the room
// never reads them. CheckPaneDocument applies the same rules for
// `wsd validate`, so an author sees every problem before an app drops a
// block.
const (
	PaneFormat = "webspace-pane/1"
	MaxPanes   = 32
	// MaxPaneTexture is the most texture pixels one pane draws to, a side;
	// MaxPanePixels the most all of a space's panes may draw to together
	// (8 M pixels, 32 MB): apps keep a frozen pane's last picture.
	MaxPaneTexture = 1024
	MaxPanePixels  = 8 << 20
	MaxPaneBytes   = 64 << 10
	MaxPaneBlocks  = 64
	MaxPaneDepth   = 4
	MaxPaneField   = 1024
	MaxPaneText    = 4096
	MaxPaneColumns = 8
	MaxPaneSlides  = 16
)

var (
	paneBindingRE = regexp.MustCompile(`^(data|vars|state|me|input)\.[A-Za-z_][A-Za-z0-9_]{0,31}$`)
	paneTemplate  = regexp.MustCompile(`\{\{\s*([^}]*?)\s*\}\}`)
)

// paneFields are the fields a block may have beside its kind key and the
// layout fields every block has (docs/schemas/pane.schema.json lists the
// same; schema_test.go checks).
var paneFields = map[string][]string{
	"slides": {"seconds"}, "button": {"name", "value", "enabled"},
	"choices":   {"name", "columns", "selected", "correct", "enabled"},
	"countdown": {"seconds"}, "progress": {"of"}, "table": {"columns", "titles"},
	"row": {"gap", "valign"}, "column": {"gap"}, "icon": {"size"}, "each": {"as", "blocks"},
	"stepper": {"min", "max", "default"}, "rating": {"of", "selected", "enabled"},
}

var paneKinds = []string{"heading", "text", "image", "slides", "row", "column", "button", "choices",
	"countdown", "progress", "table", "spacer", "divider", "badge", "icon", "each", "stepper", "rating"}

// A stepper (v0.3.1) holds a whole number from min to max, both within
// these, that buttons read as {{input.<name>}}. Apps before 0.3.1 skip
// the block and fill {{input.x}} with nothing they can count, so rules
// take a missing amount as 1: number(event.value, 1).
const (
	MaxPaneStepper     = 999
	defaultStepperLow  = 1
	defaultStepperHigh = 9
)

// A rating (0.4.0) is a row of 3 to 5 stars; a press sends pane.button
// with the rating's name and the stars as the value ("1" to "5"). Apps
// before 0.4.0 skip the block.
const (
	MinPaneRating     = 3
	MaxPaneRating     = 5
	defaultPaneRating = 5
)

// MaxPaneEach is how many items of its list an each block shows (v0.3
// M18.5); the app draws the first ones and ignores the rest.
const MaxPaneEach = 32

// Layout (v0.3 M13.22): every block may have these. Spacing steps are the
// app's named insets (UiTokens.INSETS), never pixel numbers, so a pane
// looks right at every UI scale.
var (
	paneLayoutFields = []string{"pad", "align", "width", "style", "if", "pin"}
	// panePins: "pin" keeps a document's own block under the scroll in the
	// app's pane sheet (v0.3.1).
	panePins    = []string{"bottom"}
	paneSteps   = []string{"none", "xs", "sm", "md", "lg", "xl", "xxl", "p32", "p40"}
	paneAligns  = []string{"start", "center", "end", "fill"}
	paneVAligns = []string{"top", "center", "bottom", "fill"}
	paneStyles  = []string{"plain", "card", "accent", "warning"}
	paneIconRE  = regexp.MustCompile(`^[a-z0-9-]{1,40}$`)
)

// paneFieldsOf lists every field a block of `kind` may have beside its kind key.
func paneFieldsOf(kind string) []string {
	return append(append([]string{}, paneFields[kind]...), paneLayoutFields...)
}

// PaneDocumentInfo is what wsd validate notes about a good document.
type PaneDocumentInfo struct {
	Blocks   int
	Width    float64
	Height   float64
	Texture  [2]int   // pixels the app draws it to: size x pixels_per_metre, at most MaxPaneTexture a side
	Timers   []string // countdown timer names
	Buttons  []string // button and choices names
	TextSize int
	Notes    []string // advice that does not fail the document
}

// CheckPaneDocument returns the problems of a pane document. Problems
// that stop the whole document come first and end the check.
func CheckPaneDocument(data []byte) (*PaneDocumentInfo, []string) {
	ps := &problems{}
	if len(data) > MaxPaneBytes {
		return nil, []string{fmt.Sprintf("larger than %d bytes", MaxPaneBytes)}
	}
	var root map[string]json.RawMessage
	dec := json.NewDecoder(bytes.NewReader(data))
	if err := dec.Decode(&root); err != nil {
		return nil, []string{"not a JSON object: " + err.Error()}
	}
	var format string
	if json.Unmarshal(root["format"], &format) != nil || format != PaneFormat {
		return nil, []string{fmt.Sprintf("format must be %q", PaneFormat)}
	}
	c := &paneChecker{ps: ps, info: &PaneDocumentInfo{Width: 2, Height: 1.125}}
	if raw, ok := root["size"]; ok {
		var size []float64
		if json.Unmarshal(raw, &size) != nil || len(size) != 2 {
			ps.addf("size must be [width, height] in metres")
		} else {
			for i, v := range size {
				if !finite(v) || v < 0.25 || v > 16 {
					ps.addf("size[%d] must be from 0.25 to 16 metres", i)
				}
			}
			c.info.Width, c.info.Height = size[0], size[1]
		}
	}
	ppm := 256.0
	if raw, ok := root["pixels_per_metre"]; ok {
		if json.Unmarshal(raw, &ppm) != nil || ppm < 32 || ppm > 512 {
			ps.addf("pixels_per_metre must be from 32 to 512")
			ppm = 256
		}
	}
	c.info.Texture = paneTexture(c.info.Width, c.info.Height, ppm)
	if raw, ok := root["title"]; ok {
		c.text(raw, "title", 80, true)
	}
	if raw, ok := root["gap"]; ok {
		c.word(raw, "gap", paneSteps)
	}
	c.blocks(root["blocks"], "blocks", 1)
	c.checkInputs()
	if c.fatal != "" {
		return nil, append([]string{c.fatal}, ps.list...)
	}
	c.info.Blocks = c.count
	c.info.TextSize = c.size
	return c.info, ps.list
}

type paneChecker struct {
	ps     *problems
	info   *PaneDocumentInfo
	count  int
	size   int
	fatal  string
	locals []string // item names of the each blocks around the one checked
	// Stepper names, and the input.x names bindings read (v0.3.1).
	steppers, inputs []string
}

// bound reports whether path is a binding here: data.x, vars.x, state.x,
// me.x, or (inside an each block) its item name alone or item.x.
func (c *paneChecker) bound(path string) bool {
	if paneBindingRE.MatchString(path) {
		if name, ok := strings.CutPrefix(path, "input."); ok && !contains(c.inputs, name) {
			c.inputs = append(c.inputs, name)
		}
		return true
	}
	root, rest, dotted := strings.Cut(path, ".")
	return contains(c.locals, root) && (!dotted || nameRE.MatchString(rest))
}

// checkInputs matches {{input.x}} with the steppers once the document is read.
func (c *paneChecker) checkInputs() {
	for _, in := range c.inputs {
		if !contains(c.steppers, in) {
			c.ps.addf("{{input.%s}}: the document has no stepper named %s", in, in)
		}
	}
	for _, s := range c.steppers {
		if !contains(c.inputs, s) {
			c.info.Notes = append(c.info.Notes, fmt.Sprintf("stepper %s is not read by any {{input.%s}}", s, s))
		}
	}
}

// condition checks an if or enabled: a binding, or "!" and one.
func (c *paneChecker) condition(raw json.RawMessage, where string) {
	var s string
	if json.Unmarshal(raw, &s) != nil || !c.bound(strings.TrimPrefix(s, "!")) {
		c.ps.addf("%s must be a binding such as data.ready, or !data.ready", where)
	}
}

func (c *paneChecker) text(raw json.RawMessage, where string, max int, counts bool) {
	var s string
	if json.Unmarshal(raw, &s) != nil {
		c.ps.addf("%s must be text", where)
		return
	}
	if len(s) > max {
		c.ps.addf("%s is longer than %d bytes", where, max)
	}
	for _, m := range paneTemplate.FindAllStringSubmatch(s, -1) {
		if !c.bound(m[1]) {
			c.ps.addf("%s: {{%s}} is not data.x, vars.x, state.x, me.x or input.x", where, m[1])
		}
	}
	if counts {
		c.size += len(s)
		if c.size > MaxPaneText && c.fatal == "" {
			c.fatal = fmt.Sprintf("more than %d bytes of text", MaxPaneText)
		}
	}
}

func (c *paneChecker) binding(raw json.RawMessage, where string) {
	var s string
	if json.Unmarshal(raw, &s) != nil || !c.bound(s) {
		c.ps.addf("%s must be a binding such as data.options", where)
	}
}

func (c *paneChecker) name(raw json.RawMessage, where string) string {
	var s string
	if json.Unmarshal(raw, &s) != nil || !nameRE.MatchString(s) {
		c.ps.addf("%s must be a name (letters, digits and _)", where)
		return ""
	}
	return s
}

func (c *paneChecker) path(raw json.RawMessage, where string) {
	var s string
	if json.Unmarshal(raw, &s) != nil {
		c.ps.addf("%s must be a file of the space", where)
		return
	}
	if m := paneTemplate.FindAllStringSubmatch(s, -1); len(m) > 0 {
		if len(m) != 1 || strings.TrimSpace(s) != m[0][0] || !c.bound(m[0][1]) {
			c.ps.addf("%s must be a file or one binding such as {{data.image}}", where)
		}
		return
	}
	checkRelative(c.ps, where, s)
	if strings.Contains(s, "..") {
		c.ps.addf("%s %q must not contain ..", where, s)
	}
}

// word checks that raw is one of list.
func (c *paneChecker) word(raw json.RawMessage, where string, list []string) {
	var s string
	if json.Unmarshal(raw, &s) != nil || !contains(list, s) {
		c.ps.addf("%s must be one of %s", where, strings.Join(list, ", "))
	}
}

// layout checks the layout fields every block may have.
func (c *paneChecker) layout(b map[string]json.RawMessage, w string) {
	if raw, ok := b["pad"]; ok {
		var one string
		var sides []string
		good := json.Unmarshal(raw, &one) == nil && contains(paneSteps, one)
		if !good && json.Unmarshal(raw, &sides) == nil && len(sides) >= 1 && len(sides) <= 4 {
			good = true
			for _, x := range sides {
				good = good && contains(paneSteps, x)
			}
		}
		if !good {
			c.ps.addf("%s.pad must be a spacing step or a list of 1 to 4 (%s)", w, strings.Join(paneSteps, ", "))
		}
	}
	if raw, ok := b["align"]; ok {
		c.word(raw, w+".align", paneAligns)
	}
	if raw, ok := b["style"]; ok {
		c.word(raw, w+".style", paneStyles)
	}
	if raw, ok := b["width"]; ok {
		c.number(raw, w+".width", 0.05, 1)
	}
	if raw, ok := b["gap"]; ok {
		c.word(raw, w+".gap", paneSteps)
	}
	if raw, ok := b["valign"]; ok {
		c.word(raw, w+".valign", paneVAligns)
	}
	if raw, ok := b["if"]; ok {
		c.condition(raw, w+".if")
	}
	if raw, ok := b["enabled"]; ok {
		c.condition(raw, w+".enabled")
	}
}

func (c *paneChecker) number(raw json.RawMessage, where string, lo, hi float64) {
	var n float64
	if json.Unmarshal(raw, &n) != nil || !finite(n) || n < lo || n > hi {
		c.ps.addf("%s must be a number from %g to %g", where, lo, hi)
	}
}

func (c *paneChecker) blocks(raw json.RawMessage, where string, depth int) {
	var list []map[string]json.RawMessage
	if raw == nil || json.Unmarshal(raw, &list) != nil {
		c.ps.addf("%s must be a list of blocks", where)
		return
	}
	if depth > MaxPaneDepth {
		c.fatal = fmt.Sprintf("rows, columns and each blocks nest deeper than %d", MaxPaneDepth)
		return
	}
	for i, b := range list {
		if c.fatal != "" {
			return
		}
		c.count++
		if c.count > MaxPaneBlocks {
			c.fatal = fmt.Sprintf("more than %d blocks", MaxPaneBlocks)
			return
		}
		c.block(b, fmt.Sprintf("%s[%d]", where, i), depth)
	}
}

func (c *paneChecker) block(b map[string]json.RawMessage, w string, depth int) {
	kind := ""
	for _, k := range paneKinds {
		if _, ok := b[k]; ok {
			if kind != "" {
				c.ps.addf("%s has more than one kind (%s, %s)", w, kind, k)
				return
			}
			kind = k
		}
	}
	if kind == "" {
		c.ps.addf("%s has no known kind (one of %s)", w, strings.Join(paneKinds, ", "))
		return
	}
	main := b[kind]
	kw := w + "." + kind
	allowed := paneFieldsOf(kind)
	for k := range b {
		if k != kind && !contains(allowed, k) {
			c.ps.addf("%s: %q is not a field of a %s block", w, k, kind)
		}
	}
	c.layout(b, w)
	if raw, ok := b["pin"]; ok {
		if depth == 1 {
			c.word(raw, w+".pin", panePins)
		} else {
			c.ps.addf("%s.pin is for the document's own blocks, not ones inside a row, column or each", w)
		}
	}
	switch kind {
	case "heading", "text":
		c.text(main, kw, MaxPaneField, true)
	case "image":
		c.path(main, kw)
	case "slides":
		var items []json.RawMessage
		if json.Unmarshal(main, &items) != nil || len(items) == 0 || len(items) > MaxPaneSlides {
			c.ps.addf("%s must list 1 to %d images", kw, MaxPaneSlides)
			return
		}
		for i, it := range items {
			c.path(it, fmt.Sprintf("%s[%d]", kw, i))
		}
		if raw, ok := b["seconds"]; ok {
			c.number(raw, w+".seconds", 2, 60)
		}
	case "row", "column":
		c.blocks(main, kw, depth+1)
	case "each":
		c.binding(main, kw)
		item := "item"
		if raw, ok := b["as"]; ok {
			if item = c.name(raw, w+".as"); item == "" {
				return
			}
			if contains([]string{"data", "vars", "state", "me", "input"}, item) {
				c.ps.addf("%s.as must not be data, vars, state, me or input", w)
				return
			}
		}
		c.locals = append(c.locals, item)
		c.blocks(b["blocks"], w+".blocks", depth+1)
		c.locals = c.locals[:len(c.locals)-1]
	case "button":
		c.text(main, kw, 80, true)
		if n := c.name(b["name"], w+".name"); n != "" {
			c.info.Buttons = append(c.info.Buttons, n)
		}
		if raw, ok := b["value"]; ok {
			c.text(raw, w+".value", MaxValueBytes, false)
		}
	case "choices":
		c.binding(main, kw)
		if n := c.name(b["name"], w+".name"); n != "" {
			c.info.Buttons = append(c.info.Buttons, n)
		}
		if raw, ok := b["columns"]; ok {
			c.number(raw, w+".columns", 1, 4)
		}
		for _, k := range []string{"selected", "correct"} {
			if raw, ok := b[k]; ok {
				c.binding(raw, w+"."+k)
			}
		}
	case "countdown":
		if n := c.name(main, kw); n != "" {
			c.info.Timers = append(c.info.Timers, n)
		}
		if raw, ok := b["seconds"]; ok {
			c.number(raw, w+".seconds", 0, 3600)
		}
	case "progress":
		c.binding(main, kw)
		if raw, ok := b["of"]; ok {
			c.binding(raw, w+".of")
		}
	case "table":
		c.binding(main, kw)
		var cols []json.RawMessage
		if json.Unmarshal(b["columns"], &cols) != nil || len(cols) == 0 || len(cols) > MaxPaneColumns {
			c.ps.addf("%s.columns must list 1 to %d keys", w, MaxPaneColumns)
			return
		}
		for i, col := range cols {
			c.name(col, fmt.Sprintf("%s.columns[%d]", w, i))
		}
		raw, ok := b["titles"]
		if !ok {
			c.info.Notes = append(c.info.Notes, fmt.Sprintf("%s has no titles: apps head its columns with the keys, capitalised", w))
		}
		if ok {
			var titles []json.RawMessage
			if json.Unmarshal(raw, &titles) != nil || len(titles) != len(cols) {
				c.ps.addf("%s.titles must list one heading for each column", w)
				return
			}
			for i, t := range titles {
				c.text(t, fmt.Sprintf("%s.titles[%d]", w, i), 80, true)
			}
		}
	case "stepper":
		c.stepper(b, main, w, kw)
	case "rating":
		if n := c.name(main, kw); n != "" {
			c.info.Buttons = append(c.info.Buttons, n)
		}
		if raw, ok := b["of"]; ok {
			var n float64
			if json.Unmarshal(raw, &n) != nil || n != math.Round(n) || n < MinPaneRating || n > MaxPaneRating {
				c.ps.addf("%s.of must be a whole number from %d to %d", w, MinPaneRating, MaxPaneRating)
			}
		}
		if raw, ok := b["selected"]; ok {
			c.binding(raw, w+".selected")
		}
	case "spacer":
		c.number(main, kw, 0, 200)
	case "divider", "badge":
		c.text(main, kw, 80, true)
	case "icon":
		var s string
		if json.Unmarshal(main, &s) != nil || !paneIconRE.MatchString(s) {
			c.ps.addf("%s must be an icon name such as star (lower-case letters, digits and -)", kw)
		}
		if raw, ok := b["size"]; ok {
			c.number(raw, w+".size", 12, 128)
		}
	}
}

// stepper checks a stepper: a name, and whole min <= default <= max.
func (c *paneChecker) stepper(b map[string]json.RawMessage, main json.RawMessage, w, kw string) {
	if n := c.name(main, kw); n != "" {
		if contains(c.steppers, n) {
			c.ps.addf("%s: another stepper is named %s", kw, n)
		}
		c.steppers = append(c.steppers, n)
	}
	got := map[string]float64{"min": defaultStepperLow, "max": defaultStepperHigh}
	for _, k := range []string{"min", "max", "default"} {
		raw, ok := b[k]
		if !ok {
			continue
		}
		var n float64
		if json.Unmarshal(raw, &n) != nil || !finite(n) || n < 0 || n > MaxPaneStepper || n != math.Round(n) {
			c.ps.addf("%s.%s must be a whole number from 0 to %d", w, k, MaxPaneStepper)
			continue
		}
		got[k] = n
	}
	if _, ok := b["max"]; !ok && got["min"] > got["max"] {
		got["max"] = got["min"]
	}
	if got["max"] < got["min"] {
		c.ps.addf("%s.max must not be less than min", w)
	}
	if d, ok := got["default"]; ok && (d < got["min"] || d > got["max"]) {
		c.ps.addf("%s.default must be from min to max", w)
	}
}

func contains(list []string, s string) bool {
	for _, x := range list {
		if x == s {
			return true
		}
	}
	return false
}

// paneTexture is the texture an app draws a document to (client core
// pane.cpp works it out the same way): its size times pixels_per_metre,
// shrunk to at most MaxPaneTexture a side.
func paneTexture(w, h, ppm float64) [2]int {
	x, y := w*ppm, h*ppm
	if k := float64(MaxPaneTexture) / max(x, y); k < 1 {
		x, y = x*k, y*k
	}
	return [2]int{int(math.Round(x)), int(math.Round(y))}
}
