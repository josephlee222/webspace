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
	paneBindingRE = regexp.MustCompile(`^(data|vars|state|me)\.[A-Za-z_][A-Za-z0-9_]{0,31}$`)
	paneTemplate  = regexp.MustCompile(`\{\{\s*([^}]*?)\s*\}\}`)
)

// paneFields are the fields a block may have beside its kind key
// (docs/schemas/pane.schema.json lists the same; schema_test.go checks).
var paneFields = map[string][]string{
	"slides": {"seconds"}, "button": {"name", "value"}, "choices": {"name", "columns", "selected", "correct"},
	"countdown": {"seconds"}, "progress": {"of"}, "table": {"columns", "titles"},
}

var paneKinds = []string{"heading", "text", "image", "slides", "row", "column", "button", "choices",
	"countdown", "progress", "table", "spacer"}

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
	c.blocks(root["blocks"], "blocks", 1)
	if c.fatal != "" {
		return nil, append([]string{c.fatal}, ps.list...)
	}
	c.info.Blocks = c.count
	c.info.TextSize = c.size
	return c.info, ps.list
}

type paneChecker struct {
	ps    *problems
	info  *PaneDocumentInfo
	count int
	size  int
	fatal string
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
		if !paneBindingRE.MatchString(m[1]) {
			c.ps.addf("%s: {{%s}} is not data.x, vars.x, state.x or me.x", where, m[1])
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
	if json.Unmarshal(raw, &s) != nil || !paneBindingRE.MatchString(s) {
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
		if len(m) != 1 || strings.TrimSpace(s) != m[0][0] || !paneBindingRE.MatchString(m[0][1]) {
			c.ps.addf("%s must be a file or one binding such as {{data.image}}", where)
		}
		return
	}
	checkRelative(c.ps, where, s)
	if strings.Contains(s, "..") {
		c.ps.addf("%s %q must not contain ..", where, s)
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
		c.fatal = fmt.Sprintf("rows and columns nest deeper than %d", MaxPaneDepth)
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
	allowed := paneFields[kind]
	for k := range b {
		if k != kind && !contains(allowed, k) {
			c.ps.addf("%s: %q is not a field of a %s block", w, k, kind)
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
	case "spacer":
		c.number(main, kw, 0, 200)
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
