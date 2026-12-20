package logic

import (
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"math"
	"path"
	"sort"
	"strings"

	"github.com/josephlee222/webspace/server/internal/logic/expr"
	"github.com/josephlee222/webspace/server/internal/voxfile"
)

// Build canvases (0.4.0 M20-B, docs/logic.md#canvases): a grid of blocks
// the room keeps and visitors edit, block by block. Each cell is one byte:
// 0 is empty, 1 to len(palette) a palette colour. Cell (x, y, z) has index
// x + size.x * (z + size.z * y): rows along x, then along z, then layers
// upwards, so empty upper layers make long runs.
const (
	MaxCanvases    = 32
	MaxCanvasSide  = 32
	MaxCanvasCells = 32768  // one canvas
	MaxAllCells    = 131072 // all canvases of a space
	MaxPalette     = 63     // colours; index 0 is empty
	MaxPalettes    = 16
	MinCanvasVoxel = 0.0625
	MaxCanvasVoxel = 1.0
	MaxCanvasLabel = 40 // characters
	// DefaultCanvasRange is how near (metres from the box) a builder must
	// be when the canvas gives no range: an arm's reach plus a step back
	// to see the whole thing.
	DefaultCanvasRange = 4.0
	MaxBlueprints      = 64
	MaxBlueprintKiB    = 256
	// MaxCanvasFaces caps the visible faces of one canvas (two triangles
	// each), so a detailed build cannot outgrow a phone's budget.
	MaxCanvasFaces = 6000
	// MaxEditsAMessage: a drag is one message.
	MaxEditsAMessage = 64
	// EditBytes: an edit is the cell index (2 bytes, little-endian) and the
	// colour (0 erases).
	EditBytes = 3
	// BlueprintDir holds the space's blueprints (public .vox files).
	BlueprintDir = "blueprints"
	// Slots (saved copies of builds, by a text key).
	MaxSlotKey       = 64 // bytes
	MaxPlayerSlots   = 16 // filed under one player
	MaxSlots         = 4096
	MaxSlotBytes     = 8 << 10 // stored (compressed)
	BuildersEveryone = "everyone"
	BuildersNobody   = "nobody"
)

// Input errors for Build.
var (
	// ErrNotBuilder: the player may not build on this canvas (a strike).
	ErrNotBuilder = errors.New("logic: not allowed to build here")
	// ErrTooDetailed: some edits went past MaxCanvasFaces and were left
	// out (not a strike: an honest builder hits it).
	ErrTooDetailed = errors.New("logic: this build is as detailed as a canvas allows")
)

// Canvas is a build canvas in logic.json.
type Canvas struct {
	// At is the canvas's low corner (metres); it turns about it by Yaw.
	At [3]float64 `json:"at"`
	// Size is cells along x, y (up) and z, 1 to MaxCanvasSide each.
	Size  [3]int  `json:"size"`
	Voxel float64 `json:"voxel"`
	Yaw   float64 `json:"yaw,omitempty"` // 0, 90, 180 or 270
	// Palette is a list of "#rrggbb" colours, or the name of one in
	// logic.json "palettes".
	Palette json.RawMessage `json:"palette"`
	// Initial is a .vox file of the space with the starting blocks.
	Initial string `json:"initial,omitempty"`
	// Builders is who may build at first: "nobody" (default) or
	// "everyone"; canvas_allow changes it.
	Builders string `json:"builders,omitempty"`
	// Prompt shows to visitors allowed to build, within Range metres of
	// the canvas's box.
	Prompt string  `json:"prompt,omitempty"`
	Range  float64 `json:"range,omitempty"` // default DefaultCanvasRange
}

// Cells is how many cells the canvas has.
func (c *Canvas) Cells() int { return c.Size[0] * c.Size[1] * c.Size[2] }

// Index is the cell index of (x, y, z).
func (c *Canvas) Index(x, y, z int) int { return x + c.Size[0]*(z+c.Size[2]*y) }

// Box is the canvas's bounds in the space (metres), turned by Yaw about At.
func (c *Canvas) Box() (lo, hi [3]float64) {
	w, h, d := float64(c.Size[0])*c.Voxel, float64(c.Size[1])*c.Voxel, float64(c.Size[2])*c.Voxel
	rad := c.Yaw * math.Pi / 180
	cos, sin := math.Round(math.Cos(rad)), math.Round(math.Sin(rad))
	lo, hi = c.At, c.At
	for _, p := range [][2]float64{{0, 0}, {w, 0}, {0, d}, {w, d}} {
		// Godot's turn about +Y: (x, z) -> (x cos + z sin, -x sin + z cos).
		x, z := c.At[0]+p[0]*cos+p[1]*sin, c.At[2]-p[0]*sin+p[1]*cos
		lo[0], hi[0] = math.Min(lo[0], x), math.Max(hi[0], x)
		lo[2], hi[2] = math.Min(lo[2], z), math.Max(hi[2], z)
	}
	hi[1] = c.At[1] + h
	return lo, hi
}

// Edit is one block change: Colour 0 erases.
type Edit struct {
	Index  uint16
	Colour uint8
}

// DecodeEdits reads packed edits (EditBytes each), at most
// MaxEditsAMessage of them.
func DecodeEdits(b []byte) ([]Edit, error) {
	if len(b)%EditBytes != 0 || len(b) > MaxEditsAMessage*EditBytes {
		return nil, ErrBadInput
	}
	out := make([]Edit, len(b)/EditBytes)
	for i := range out {
		out[i] = Edit{Index: binary.LittleEndian.Uint16(b[i*EditBytes:]), Colour: b[i*EditBytes+2]}
	}
	return out, nil
}

// EncodeEdits packs edits for the wire.
func EncodeEdits(edits []Edit) []byte {
	out := make([]byte, len(edits)*EditBytes)
	for i, e := range edits {
		binary.LittleEndian.PutUint16(out[i*EditBytes:], e.Index)
		out[i*EditBytes+2] = e.Colour
	}
	return out
}

// EncodeCells run-length encodes cells as (run length - 1, colour) byte
// pairs: a typical 16³ build is well under 1 KB.
func EncodeCells(cells []byte) []byte {
	var out []byte
	for i := 0; i < len(cells); {
		c, n := cells[i], 1
		for i+n < len(cells) && cells[i+n] == c && n < 256 {
			n++
		}
		out = append(out, byte(n-1), c)
		i += n
	}
	return out
}

// DecodeCells reverses EncodeCells for a canvas of n cells.
func DecodeCells(rle []byte, n int) ([]byte, error) {
	if len(rle)%2 != 0 {
		return nil, errors.New("canvas cells: odd run-length bytes")
	}
	out := make([]byte, 0, n)
	for i := 0; i < len(rle); i += 2 {
		run := int(rle[i]) + 1
		if len(out)+run > n {
			return nil, fmt.Errorf("canvas cells: more than %d cells", n)
		}
		for k := 0; k < run; k++ {
			out = append(out, rle[i+1])
		}
	}
	if len(out) != n {
		return nil, fmt.Errorf("canvas cells: %d cells, want %d", len(out), n)
	}
	return out, nil
}

// blueprint is a .vox file turned into canvas axes: cell (x, y, z) is file
// cube (x, size.z - 1 - z, y) of its grid (the file's z is up and its y
// points north, -Z in the space, as in voxel spaces).
type blueprint struct {
	size  [3]int
	cells []byte
	count int
	top   uint8 // the highest colour it uses
}

func (b *blueprint) at(x, y, z int) uint8 {
	if x >= b.size[0] || y >= b.size[1] || z >= b.size[2] {
		return 0
	}
	return b.cells[x+b.size[0]*(z+b.size[2]*y)]
}

func blueprintOf(w *voxfile.World) *blueprint {
	b := &blueprint{size: [3]int{w.Size[0], w.Size[2], w.Size[1]}}
	b.cells = make([]byte, w.Size[0]*w.Size[1]*w.Size[2])
	for y := 0; y < b.size[1]; y++ {
		for z := 0; z < b.size[2]; z++ {
			for x := 0; x < b.size[0]; x++ {
				c := w.At(x, b.size[2]-1-z, y)
				b.cells[x+b.size[0]*(z+b.size[2]*y)] = c
				if c != 0 {
					b.count++
					b.top = max(b.top, c)
				}
			}
		}
	}
	return b
}

// canvasProg is what Load works out for each canvas.
type canvasProg struct {
	colours int    // palette length
	initial []byte // starting cells
	faces   int    // their visible faces
	count   int
}

// readBlueprint reads a .vox of the space for a canvas.
func readBlueprint(fsys fs.FS, ref string) (*blueprint, error) {
	data, err := readFileMax(fsys, ref, MaxBlueprintKiB<<10)
	if err != nil {
		return nil, err
	}
	w, err := voxfile.Read(data)
	if err != nil {
		return nil, err
	}
	if w.Size[0] > MaxCanvasSide || w.Size[1] > MaxCanvasSide || w.Size[2] > MaxCanvasSide {
		return nil, fmt.Errorf("its blocks span %v, more than %d a side", w.Size, MaxCanvasSide)
	}
	b := blueprintOf(w)
	if b.top > MaxPalette {
		return nil, fmt.Errorf("it uses colour %d; canvases have at most %d", b.top, MaxPalette)
	}
	return b, nil
}

func readFileMax(fsys fs.FS, name string, limit int) ([]byte, error) {
	data, err := fs.ReadFile(fsys, name)
	if err != nil {
		if isNotExist(err) {
			return nil, errNotFound
		}
		return nil, err
	}
	if len(data) > limit {
		return nil, fmt.Errorf("larger than %d bytes", limit)
	}
	return data, nil
}

// checkCanvases checks logic.json canvases and palettes, reads their
// starting .vox files and the space's blueprints.
func (p *Program) loadCanvases(fsys fs.FS, file string, ps *problems) {
	pub := p.Public
	p.canvases = map[string]*canvasProg{}
	p.blueprints = map[string]*blueprint{}
	if len(pub.Palettes) > MaxPalettes {
		ps.addf("%s: more than %d palettes", file, MaxPalettes)
	}
	for _, n := range sortedKeys(pub.Palettes) {
		checkName(ps, file+": palettes."+n, n)
		checkPalette(ps, file+": palettes."+n, pub.Palettes[n])
	}
	if len(pub.Canvases) > MaxCanvases {
		ps.addf("%s: more than %d canvases", file, MaxCanvases)
	}
	total := 0
	for _, n := range sortedKeys(pub.Canvases) {
		label := file + ": canvases." + n
		cdef := pub.Canvases[n]
		c := &cdef
		checkName(ps, label, n)
		for what, clash := range map[string]bool{"an interactable": has(pub.Interactables, n), "an NPC": has(pub.Npcs, n),
			"a prop set": has(pub.Sets, n)} {
			if clash {
				ps.addf("%s: %s has the same name (interact targets must differ)", label, what)
			}
		}
		ok := true
		for k := range 3 {
			if c.Size[k] < 1 || c.Size[k] > MaxCanvasSide {
				ps.addf("%s.size must be 1 to %d cells on each axis", label, MaxCanvasSide)
				ok = false
				break
			}
		}
		if ok && c.Cells() > MaxCanvasCells {
			ps.addf("%s: %d cells, at most %d", label, c.Cells(), MaxCanvasCells)
			ok = false
		}
		if ok {
			total += c.Cells()
		}
		if !finite(c.At[:]...) || !finite(c.Voxel, c.Yaw, c.Range) {
			ps.addf("%s: at, voxel, yaw and range must be numbers", label)
			ok = false
		}
		if c.Voxel < MinCanvasVoxel || c.Voxel > MaxCanvasVoxel {
			ps.addf("%s.voxel must be %g to %g m", label, MinCanvasVoxel, MaxCanvasVoxel)
		}
		if math.Mod(c.Yaw, 90) != 0 || c.Yaw < 0 || c.Yaw >= 360 {
			ps.addf("%s.yaw must be 0, 90, 180 or 270", label)
		}
		if c.Range < 0 || c.Range > MaxInteractRange {
			ps.addf("%s.range must be 0 to %g m", label, MaxInteractRange)
		}
		if len([]rune(c.Prompt)) > MaxPrompt {
			ps.addf("%s.prompt is longer than %d characters", label, MaxPrompt)
		}
		if c.Builders != "" && c.Builders != BuildersEveryone && c.Builders != BuildersNobody {
			ps.addf("%s.builders must be \"everyone\" or \"nobody\"", label)
		}
		colours := p.paletteLen(c.Palette, label+".palette", ps)
		if !ok {
			continue
		}
		cp := &canvasProg{colours: colours, initial: make([]byte, c.Cells())}
		if c.Initial != "" {
			checkRelative(ps, label+".initial", c.Initial)
			if b, err := readBlueprint(fsys, c.Initial); err != nil {
				ps.addf("%s.initial %s: %v", label, c.Initial, err)
			} else if !fits(b, c) {
				ps.addf("%s.initial %s: its blocks span %v, larger than the canvas %v", label, c.Initial, b.size, c.Size)
			} else if int(b.top) > colours {
				ps.addf("%s.initial %s uses colour %d; the palette has %d", label, c.Initial, b.top, colours)
			} else {
				copyBlueprint(cp.initial, c, b)
			}
		}
		cp.faces, cp.count = countFaces(cp.initial, c)
		if cp.faces > MaxCanvasFaces {
			ps.addf("%s.initial has %d visible faces, more than %d", label, cp.faces, MaxCanvasFaces)
		}
		p.canvases[n] = cp
	}
	if total > MaxAllCells {
		ps.addf("%s: canvases have %d cells in all, at most %d", file, total, MaxAllCells)
	}
	checkOverlaps(pub.Canvases, file, ps)
	entries, err := fs.ReadDir(fsys, BlueprintDir)
	if err != nil {
		return // no blueprints folder
	}
	n := 0
	for _, e := range entries {
		name := e.Name()
		if e.IsDir() || strings.ToLower(path.Ext(name)) != ".vox" {
			continue
		}
		n++
		if n > MaxBlueprints {
			ps.addf("%s/: more than %d blueprints", BlueprintDir, MaxBlueprints)
			break
		}
		ref := BlueprintDir + "/" + name
		b, err := readBlueprint(fsys, ref)
		if err != nil {
			ps.addf("%s: %v", ref, err)
			continue
		}
		p.blueprints[ref] = b
	}
}

// checkOverlaps refuses canvases whose boxes share space: their blocks
// would grow into each other and a tap could pick either.
func checkOverlaps(canvases map[string]Canvas, file string, ps *problems) {
	names := sortedKeys(canvases)
	for i, a := range names {
		ca := canvases[a]
		alo, ahi := ca.Box()
		for _, b := range names[i+1:] {
			cb := canvases[b]
			blo, bhi := cb.Box()
			if overlap(alo, ahi, blo, bhi) {
				ps.addf("%s: canvases %s and %s overlap (move one, or make it smaller)", file, a, b)
			}
		}
	}
}

// overlap reports whether two boxes share space (touching is fine).
func overlap(alo, ahi, blo, bhi [3]float64) bool {
	const eps = 1e-6
	for k := range 3 {
		if ahi[k] <= blo[k]+eps || bhi[k] <= alo[k]+eps {
			return false
		}
	}
	return true
}

// CanvasNotes is advice about the canvases and blueprints that does not
// fail a space (wsd validate prints it): each canvas's size and starting
// blocks, canvases nobody can ever change, blueprints no canvas can hold.
func (p *Program) CanvasNotes() []string {
	var out []string
	pub := p.Public
	for _, n := range sortedKeys(pub.Canvases) {
		c, cp := pub.Canvases[n], p.canvases[n]
		if cp == nil {
			continue
		}
		lo, hi := c.Box()
		out = append(out, fmt.Sprintf("canvas %s: %dx%dx%d cells of %g m (%.4g x %.4g x %.4g m), %d colours, %d blocks "+
			"and %d of %d faces at the start", n, c.Size[0], c.Size[1], c.Size[2], c.Voxel, hi[0]-lo[0], hi[1]-lo[1],
			hi[2]-lo[2], cp.colours, cp.count, cp.faces, MaxCanvasFaces))
		if c.Builders != BuildersEveryone && !p.canvasRuled[n] && !p.canvasRuled["*"] {
			out = append(out, fmt.Sprintf("canvas %s: nobody may build on it and no rule changes it "+
				"(builders \"everyone\", or canvas_allow in a rule)", n))
		}
	}
	for _, ref := range sortedKeys(p.blueprints) {
		b, fitsOne := p.blueprints[ref], false
		for n, c := range pub.Canvases {
			if cp := p.canvases[n]; cp != nil && fits(b, &c) && int(b.top) <= cp.colours {
				fitsOne = true
				break
			}
		}
		if !fitsOne {
			out = append(out, fmt.Sprintf("%s: %dx%dx%d cells using colour %d fits no canvas, so canvas_ghost and "+
				"canvas_match can not use it", ref, b.size[0], b.size[1], b.size[2], b.top))
		}
	}
	return out
}

func has[V any](m map[string]V, k string) bool {
	_, ok := m[k]
	return ok
}

func checkPalette(ps *problems, label string, list []string) {
	if len(list) == 0 || len(list) > MaxPalette {
		ps.addf("%s must list 1 to %d colours", label, MaxPalette)
	}
	for i, c := range list {
		if !isColour(c) {
			ps.addf("%s[%d] %q must be #rrggbb", label, i, c)
		}
	}
}

// paletteLen checks a canvas's palette (a list, or a palettes name) and
// returns how many colours it has.
func (p *Program) paletteLen(raw json.RawMessage, label string, ps *problems) int {
	var name string
	if json.Unmarshal(raw, &name) == nil {
		list, ok := p.Public.Palettes[name]
		if !ok {
			ps.addf("%s %q is not in palettes", label, name)
			return 0
		}
		return len(list)
	}
	var list []string
	if err := json.Unmarshal(raw, &list); err != nil {
		ps.addf("%s must be a list of #rrggbb colours or the name of one in palettes", label)
		return 0
	}
	checkPalette(ps, label, list)
	return len(list)
}

func fits(b *blueprint, c *Canvas) bool {
	return b.size[0] <= c.Size[0] && b.size[1] <= c.Size[1] && b.size[2] <= c.Size[2]
}

// copyBlueprint writes b's blocks into cells at the canvas's low corner.
func copyBlueprint(cells []byte, c *Canvas, b *blueprint) {
	for y := 0; y < b.size[1]; y++ {
		for z := 0; z < b.size[2]; z++ {
			for x := 0; x < b.size[0]; x++ {
				cells[c.Index(x, y, z)] = b.at(x, y, z)
			}
		}
	}
}

// neighbours are the six cells next to i (-1 outside the canvas).
func neighbours(c *Canvas, i int) [6]int {
	sx, sz := c.Size[0], c.Size[2]
	x, z, y := i%sx, (i/sx)%sz, i/(sx*sz)
	out := [6]int{-1, -1, -1, -1, -1, -1}
	if x > 0 {
		out[0] = i - 1
	}
	if x < sx-1 {
		out[1] = i + 1
	}
	if z > 0 {
		out[2] = i - sx
	}
	if z < sz-1 {
		out[3] = i + sx
	}
	if y > 0 {
		out[4] = i - sx*sz
	}
	if y < c.Size[1]-1 {
		out[5] = i + sx*sz
	}
	return out
}

// countFaces is how many faces of filled cells touch an empty cell or the
// canvas's edge, and how many cells are filled.
func countFaces(cells []byte, c *Canvas) (faces, count int) {
	for i, v := range cells {
		if v == 0 {
			continue
		}
		count++
		for _, n := range neighbours(c, i) {
			if n < 0 || cells[n] == 0 {
				faces++
			}
		}
	}
	return faces, count
}

// faceChange is how the visible faces change when cell i fills (fill) or
// empties.
func faceChange(cells []byte, c *Canvas, i int, fill bool) int {
	d := 0
	for _, n := range neighbours(c, i) {
		if n >= 0 && cells[n] != 0 {
			d-- // the neighbour's face towards i hides (or shows, below)
		} else {
			d++
		}
	}
	if !fill {
		d = -d
	}
	return d
}

// ---- room state ----

// canvasState is a canvas now.
type canvasState struct {
	def      *Canvas
	prog     *canvasProg
	cells    []byte
	rev      uint32
	faces    int
	count    int
	everyone bool
	builders map[string]bool // KeyIDs, when not everyone
	ghost    string
	owner    string
	label    string
	saveDue  bool
}

// CanvasState is a canvas for apps: its cells (run-length; nil when only
// the rest changed), revision and who may build.
type CanvasState struct {
	Rev   uint32 `json:"rev"`
	Size  [3]int `json:"size"`
	Cells []byte `json:"cells,omitempty"`
	// Everyone may build, or the players with these KeyIDs.
	Everyone bool     `json:"everyone,omitempty"`
	Builders []string `json:"builders,omitempty"`
	Ghost    string   `json:"ghost,omitempty"`
	Owner    string   `json:"owner,omitempty"`
	Label    string   `json:"label,omitempty"`
}

// CanBuild reports whether the player with KeyID key may build on it.
func (c *CanvasState) CanBuild(key string) bool {
	if c.Everyone {
		return true
	}
	for _, b := range c.Builders {
		if b == key && key != "" {
			return true
		}
	}
	return false
}

// CanvasBatch is the edits one player made to one canvas in a tick, as the
// room applied them: everyone gets them, and the builder's app confirms its
// own up to Seq (or rolls back the ones left out).
type CanvasBatch struct {
	Canvas string
	Rev    uint32 // after these edits
	By     uint32
	Seq    uint32
	Edits  []Edit
}

// canvasEvent gathers one player's edits to one canvas in a tick, for one
// canvas.changed.
type canvasEvent struct {
	canvas         string
	who            uint32
	placed, erased int
}

func (e *Engine) initCanvases() {
	e.canvases = map[string]*canvasState{}
	for n, c := range e.p.Public.Canvases {
		cp := e.p.canvases[n]
		if cp == nil {
			continue
		}
		def := c
		cv := &canvasState{def: &def, prog: cp, cells: append([]byte(nil), cp.initial...), faces: cp.faces,
			count: cp.count, everyone: c.Builders == BuildersEveryone, builders: map[string]bool{}}
		e.canvases[n] = cv
	}
}

func (cv *canvasState) state(withCells bool) CanvasState {
	out := CanvasState{Rev: cv.rev, Size: cv.def.Size, Everyone: cv.everyone, Ghost: cv.ghost, Owner: cv.owner,
		Label: cv.label}
	if withCells {
		out.Cells = EncodeCells(cv.cells)
	}
	for k := range cv.builders {
		out.Builders = append(out.Builders, k)
	}
	sort.Strings(out.Builders)
	return out
}

func (cv *canvasState) canBuild(pl *player) bool {
	return cv.everyone || (pl.keyID != "" && cv.builders[pl.keyID])
}

// Build is a player's block edits to a canvas (packed, see DecodeEdits),
// with the app's sequence number. Edits the room applies go out to
// everyone with the next tick; an echo with seq goes out even when none
// was applied, so the builder's app can roll back.
func (e *Engine) Build(id uint32, target string, seq uint32, packed []byte) error {
	pl := e.byID[id]
	if pl == nil {
		return ErrUnknownPlayer
	}
	cv := e.canvases[target]
	if cv == nil {
		return ErrUnknownTarget
	}
	var applied []Edit
	defer func() { e.echo(target, cv, id, seq, applied) }()
	edits, err := DecodeEdits(packed)
	if err != nil {
		return err
	}
	cells := len(cv.cells)
	for _, ed := range edits {
		if int(ed.Index) >= cells || int(ed.Colour) > cv.prog.colours {
			return ErrBadInput
		}
	}
	if !cv.canBuild(pl) {
		return ErrNotBuilder
	}
	r := cv.def.Range
	if r == 0 {
		r = DefaultCanvasRange
	}
	lo, hi := cv.def.Box()
	if !pl.hasPos || boxDist(pl.pos, lo, hi) > r+InteractSlack {
		return ErrTooFar
	}
	if e.paused != "" {
		return ErrPaused
	}
	ev := e.canvasEv(target, id)
	capped := false
	for _, ed := range edits {
		i := int(ed.Index)
		old := cv.cells[i]
		if old == ed.Colour {
			continue
		}
		d := 0
		if old == 0 || ed.Colour == 0 {
			d = faceChange(cv.cells, cv.def, i, ed.Colour != 0)
		}
		if d > 0 && cv.faces+d > MaxCanvasFaces {
			capped = true
			continue
		}
		cv.faces += d
		cv.cells[i] = ed.Colour
		switch {
		case old == 0:
			cv.count++
			ev.placed++
		case ed.Colour == 0:
			cv.count--
			ev.erased++
		default:
			ev.placed++ // a colour change counts as placing
		}
		applied = append(applied, ed)
	}
	if len(applied) > 0 {
		cv.rev++
		cv.saveDue = e.p.canvasSaved[target]
	}
	if capped {
		return ErrTooDetailed
	}
	return nil
}

// RefuseBuild echoes an empty batch for edits the room would not even
// look at (over the rate budget), so the builder's app rolls them back.
func (e *Engine) RefuseBuild(id uint32, target string, seq uint32) {
	if cv := e.canvases[target]; cv != nil && e.byID[id] != nil {
		e.echo(target, cv, id, seq, nil)
	}
}

// echo queues the batch for the room to send; consecutive messages from
// one player to one canvas within a tick share a batch.
func (e *Engine) echo(name string, cv *canvasState, by, seq uint32, edits []Edit) {
	if n := len(e.batches); n > 0 {
		last := &e.batches[n-1]
		if last.Canvas == name && last.By == by {
			last.Edits = append(last.Edits, edits...)
			last.Seq, last.Rev = seq, cv.rev
			return
		}
	}
	e.batches = append(e.batches, CanvasBatch{Canvas: name, Rev: cv.rev, By: by, Seq: seq, Edits: edits})
}

// TakeCanvasBatches returns the edits applied since the last call.
func (e *Engine) TakeCanvasBatches() []CanvasBatch {
	out := e.batches
	e.batches = nil
	return out
}

func (e *Engine) canvasEv(canvas string, who uint32) *canvasEvent {
	for _, ce := range e.canvasEvs {
		if ce.canvas == canvas && ce.who == who {
			return ce
		}
	}
	ce := &canvasEvent{canvas: canvas, who: who}
	e.canvasEvs = append(e.canvasEvs, ce)
	return ce
}

// fireCanvasEvents runs canvas.changed once per canvas and builder for the
// last tick's edits, and saves the canvases that changed.
func (e *Engine) fireCanvasEvents() {
	evs := e.canvasEvs
	e.canvasEvs = nil
	for _, ce := range evs {
		if ce.placed+ce.erased == 0 || e.paused != "" {
			continue
		}
		e.queue = append(e.queue, event{kind: "canvas.changed", canvas: ce.canvas, who: ce.who, placed: ce.placed,
			erased: ce.erased, count: e.canvases[ce.canvas].count})
	}
	e.drain()
	e.saveCanvases()
}

func (e *Engine) saveCanvases() {
	for _, n := range sortedKeys(e.canvases) {
		cv := e.canvases[n]
		if !cv.saveDue {
			continue
		}
		cv.saveDue = false
		if e.opts.Saved == nil {
			continue
		}
		if err := e.opts.Saved.SetCanvas(n, PackCanvas(cv.def.Size, cv.cells)); err != nil {
			e.errorf("canvas %s not saved: %v", n, err)
		}
	}
}

// PackCanvas is a saved canvas as the store keeps it: its size (a byte
// each), then its run-length cells. With the size along, a canvas that
// logic.json made larger or smaller keeps what still fits, and wsd data
// can export it without the space's files.
func PackCanvas(size [3]int, cells []byte) []byte {
	return append([]byte{byte(size[0]), byte(size[1]), byte(size[2])}, EncodeCells(cells)...)
}

// UnpackCanvas reads PackCanvas.
func UnpackCanvas(packed []byte) ([3]int, []byte, error) {
	if len(packed) < 3 {
		return [3]int{}, nil, ErrBadInput
	}
	size := [3]int{int(packed[0]), int(packed[1]), int(packed[2])}
	cells, err := DecodeCells(packed[3:], size[0]*size[1]*size[2])
	return size, cells, err
}

// loadCanvasCells puts stored cells in place (at room start, or when
// another room of the space changed a saved canvas).
func (e *Engine) loadCanvasCells(name string, packed []byte) {
	cv := e.canvases[name]
	if cv == nil || !e.p.canvasSaved[name] {
		return
	}
	size, cells, err := UnpackCanvas(packed)
	if err != nil {
		e.errorf("saved canvas %s: %v; it starts over", name, err)
		return
	}
	if size != cv.def.Size {
		cells = fitCells(cells, size, cv.def)
	}
	e.setCells(name, cv, cells)
}

// setCells replaces a canvas's cells (clear, copy, load); apps get them all.
func (e *Engine) setCells(name string, cv *canvasState, cells []byte) {
	for i, v := range cells {
		if int(v) > cv.prog.colours {
			cells[i] = 0 // a colour the palette lost
		}
	}
	cv.cells = cells
	cv.faces, cv.count = countFaces(cells, cv.def)
	cv.rev++
	e.d.canvasCells[name] = true
	e.d.canvases[name] = true
}

func boxDist(p, lo, hi [3]float64) float64 {
	d := 0.0
	for k := range 3 {
		v := math.Max(0, math.Max(lo[k]-p[k], p[k]-hi[k]))
		d += v * v
	}
	return math.Sqrt(d)
}

// ---- actions ----

// canvasArg finds the canvas an action or function names.
func (s *scope) canvasArg(t *expr.Template) (string, *canvasState, error) {
	n, err := t.Render(s)
	if err != nil {
		return "", nil, err
	}
	cv := s.e.canvases[n]
	if cv == nil {
		return "", nil, fmt.Errorf("%q is not a canvas", n)
	}
	return n, cv, nil
}

func (s *scope) doCanvas(a *action) error {
	e := s.e
	if a.verb == "canvas_drop" {
		slot, err := s.slotKey(a.val)
		if err != nil {
			return err
		}
		return e.dropSlot(slot)
	}
	name, cv, err := s.canvasArg(a.canvas)
	if err != nil {
		return err
	}
	switch a.verb {
	case "canvas_clear":
		e.setCells(name, cv, make([]byte, len(cv.cells)))
		cv.saveDue = e.p.canvasSaved[name]
	case "canvas_copy":
		from, src, err := s.canvasArg(a.tmpl)
		if err != nil {
			return err
		}
		if from == name {
			return nil
		}
		e.setCells(name, cv, fitCells(src.cells, src.def.Size, cv.def))
		cv.saveDue = e.p.canvasSaved[name]
	case "canvas_allow":
		v, err := s.eval(a.who)
		if err != nil {
			return err
		}
		everyone, keys, err := s.builderKeys(v, a.who)
		if err != nil {
			return err
		}
		cv.everyone, cv.builders = everyone, keys
		e.d.canvases[name] = true
	case "canvas_ghost":
		v, err := s.eval(a.val)
		if err != nil {
			return err
		}
		ref, ok := v.Text()
		if !ok && !v.IsNull() {
			return fmt.Errorf("canvas_ghost blueprint: %q gave a %s, need a file name", a.val.Source(), v.Kind())
		}
		if ref != "" {
			b := e.p.blueprints[ref]
			if b == nil {
				return fmt.Errorf("canvas_ghost: %q is not a blueprint (a .vox in %s/)", ref, BlueprintDir)
			}
			if !fits(b, cv.def) || int(b.top) > cv.prog.colours {
				return fmt.Errorf("canvas_ghost: %s does not fit canvas %s", ref, name)
			}
		}
		if cv.ghost != ref {
			cv.ghost = ref
			e.d.canvases[name] = true
		}
	case "canvas_label":
		l, err := a.tmpl.Render(s)
		if err != nil {
			return err
		}
		if r := []rune(l); len(r) > MaxCanvasLabel {
			l = string(r[:MaxCanvasLabel])
		}
		if cv.label != l {
			cv.label = l
			e.d.canvases[name] = true
		}
	case "canvas_owner":
		key := ""
		if a.who != nil {
			v, err := s.eval(a.who)
			if err != nil {
				return err
			}
			if key, err = s.playerKey(v, a.who); err != nil {
				return err
			}
		}
		if cv.owner != key {
			cv.owner = key
			e.d.canvases[name] = true
		}
	case "canvas_store":
		slot, err := s.slotKey(a.key)
		if err != nil {
			return err
		}
		owner := ""
		if a.player {
			if s.player == nil {
				return errors.New("canvas_store player: there is no current player")
			}
			owner = s.player.keyID
		}
		return e.storeSlot(slot, owner, cv)
	case "canvas_load":
		slot, err := s.slotKey(a.key)
		if err != nil {
			return err
		}
		sl, ok := e.slot(slot)
		if !ok {
			return nil // nothing saved there: the canvas stays as it is
		}
		cells, err := DecodeCells(sl.Cells, sl.Size[0]*sl.Size[1]*sl.Size[2])
		if err != nil {
			return fmt.Errorf("canvas_load %s: %v", slot, err)
		}
		e.setCells(name, cv, fitCells(cells, sl.Size, cv.def))
		cv.saveDue = e.p.canvasSaved[name]
	}
	return nil
}

// fitCells copies cells of a canvas of size from into one shaped like to,
// by position from the low corner; what does not fit is left out.
func fitCells(cells []byte, from [3]int, to *Canvas) []byte {
	out := make([]byte, to.Cells())
	src := &Canvas{Size: from}
	for y := 0; y < min(from[1], to.Size[1]); y++ {
		for z := 0; z < min(from[2], to.Size[2]); z++ {
			for x := 0; x < min(from[0], to.Size[0]); x++ {
				out[to.Index(x, y, z)] = cells[src.Index(x, y, z)]
			}
		}
	}
	return out
}

// playerKey is a player's KeyID from a player id or a KeyID.
func (s *scope) playerKey(v expr.Value, x *expr.Expr) (string, error) {
	if n, ok := v.Num(); ok {
		pl := s.e.byID[uint32(n)]
		if pl == nil {
			return "", nil
		}
		return pl.keyID, nil
	}
	if t, ok := v.Text(); ok {
		return t, nil
	}
	if v.IsNull() {
		return "", nil
	}
	return "", fmt.Errorf("%q gave a %s, need a player id or player.key", x.Source(), v.Kind())
}

// builderKeys reads canvas_allow's who: "everyone", "nobody", or a list of
// player ids and player keys.
func (s *scope) builderKeys(v expr.Value, x *expr.Expr) (bool, map[string]bool, error) {
	keys := map[string]bool{}
	if t, ok := v.Text(); ok {
		switch t {
		case BuildersEveryone:
			return true, keys, nil
		case BuildersNobody:
			return false, keys, nil
		}
		keys[t] = true
		return false, keys, nil
	}
	list, ok := v.List()
	if !ok {
		if v.Kind() == expr.Num {
			k, err := s.playerKey(v, x)
			if k != "" {
				keys[k] = true
			}
			return false, keys, err
		}
		return false, nil, fmt.Errorf("canvas_allow who: %q gave a %s, need 'everyone', 'nobody' or a list of players",
			x.Source(), v.Kind())
	}
	for _, it := range list {
		k, err := s.playerKey(it, x)
		if err != nil {
			return false, nil, err
		}
		if k != "" {
			keys[k] = true
		}
	}
	return false, keys, nil
}

// ---- slots ----

// SavedSlot is a stored copy of a build.
type SavedSlot struct {
	Size    [3]int
	Cells   []byte // run-length
	Owner   string // KeyID of the player it is filed under ("" for the room)
	SavedAt int64  // Unix seconds
}

func (s *scope) slotKey(x *expr.Expr) (string, error) {
	v, err := s.eval(x)
	if err != nil {
		return "", err
	}
	t, ok := v.Text()
	if !ok || t == "" || len(t) > MaxSlotKey {
		return "", fmt.Errorf("slot: %q must give text of 1 to %d bytes", x.Source(), MaxSlotKey)
	}
	return t, nil
}

func (e *Engine) slot(key string) (SavedSlot, bool) {
	if e.opts.Saved != nil {
		return e.opts.Saved.Slot(key)
	}
	sl, ok := e.memSlots[key]
	return sl, ok
}

func (e *Engine) storeSlot(key, owner string, cv *canvasState) error {
	sl := SavedSlot{Size: cv.def.Size, Cells: EncodeCells(cv.cells), Owner: owner, SavedAt: e.opts.Wall().Unix()}
	if e.opts.Saved != nil {
		return e.opts.Saved.SetSlot(key, sl)
	}
	if _, ok := e.memSlots[key]; !ok && len(e.memSlots) >= MaxSlots {
		return fmt.Errorf("a space keeps at most %d slots", MaxSlots)
	}
	if owner != "" {
		n := 0
		for k, x := range e.memSlots {
			if x.Owner == owner && k != key {
				n++
			}
		}
		if n >= MaxPlayerSlots {
			return fmt.Errorf("a player keeps at most %d slots", MaxPlayerSlots)
		}
	}
	e.memSlots[key] = sl
	return nil
}

func (e *Engine) dropSlot(key string) error {
	if e.opts.Saved != nil {
		return e.opts.Saved.DropSlot(key)
	}
	delete(e.memSlots, key)
	return nil
}

// ---- functions ----

func addCanvasFuncs(m map[string]*expr.Func) {
	canvasNamed := func(env expr.Env, v expr.Value, fn string) (*canvasState, error) {
		n, _ := v.Text()
		cv := env.(*scope).e.canvases[n]
		if cv == nil {
			return nil, fmt.Errorf("%s(%q): no such canvas", fn, n)
		}
		return cv, nil
	}
	blueprintNamed := func(env expr.Env, v expr.Value, fn string) (*blueprint, error) {
		n, _ := v.Text()
		b := env.(*scope).e.p.blueprints[n]
		if b == nil {
			return nil, fmt.Errorf("%s(%q): not a blueprint (a .vox in %s/)", fn, n, BlueprintDir)
		}
		return b, nil
	}
	// canvas_count('bench1'): how many cells are filled.
	m["canvas_count"] = &expr.Func{Min: 1, Max: 1, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		cv, err := canvasNamed(env, a[0], "canvas_count")
		if err != nil {
			return expr.Value{}, err
		}
		return expr.NumValue(float64(cv.count)), nil
	}}
	// canvas_match('bench1', 'blueprints/house.vox'): {percent, correct,
	// missing, extra}; percent = correct / (blueprint blocks + extra).
	m["canvas_match"] = &expr.Func{Min: 2, Max: 2, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		cv, err := canvasNamed(env, a[0], "canvas_match")
		if err != nil {
			return expr.Value{}, err
		}
		b, err := blueprintNamed(env, a[1], "canvas_match")
		if err != nil {
			return expr.Value{}, err
		}
		correct, missing, extra := Match(cv.cells, cv.def, b)
		pct := 100.0
		if d := b.count + extra; d > 0 {
			pct = math.Floor(1000*float64(correct)/float64(d)) / 10
		}
		return expr.MapValue(map[string]expr.Value{"percent": expr.NumValue(pct),
			"correct": expr.NumValue(float64(correct)), "missing": expr.NumValue(float64(missing)),
			"extra": expr.NumValue(float64(extra))}), nil
	}}
	// canvas_slot('free:' + player.key): {count, saved_at} or null.
	m["canvas_slot"] = &expr.Func{Min: 1, Max: 1, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		key, ok := a[0].Text()
		if !ok {
			return expr.Value{}, errors.New("canvas_slot() needs a slot name")
		}
		sl, ok := env.(*scope).e.slot(key)
		if !ok {
			return expr.NullValue(), nil
		}
		n := sl.Size[0] * sl.Size[1] * sl.Size[2]
		cells, err := DecodeCells(sl.Cells, n)
		if err != nil {
			return expr.NullValue(), nil
		}
		count := 0
		for _, c := range cells {
			if c != 0 {
				count++
			}
		}
		return expr.MapValue(map[string]expr.Value{"count": expr.NumValue(float64(count)),
			"saved_at": expr.NumValue(float64(sl.SavedAt))}), nil
	}}
	// blueprint_size('blueprints/house.vox'): {x, y, z, count}.
	m["blueprint_size"] = &expr.Func{Min: 1, Max: 1, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		b, err := blueprintNamed(env, a[0], "blueprint_size")
		if err != nil {
			return expr.Value{}, err
		}
		return expr.MapValue(map[string]expr.Value{"x": expr.NumValue(float64(b.size[0])),
			"y": expr.NumValue(float64(b.size[1])), "z": expr.NumValue(float64(b.size[2])),
			"count": expr.NumValue(float64(b.count))}), nil
	}}
}

// Match compares a canvas with a blueprint at its low corner: blocks in the
// right place and colour, blueprint blocks not (yet) matched, and blocks
// where the blueprint has none.
func Match(cells []byte, c *Canvas, b *blueprint) (correct, missing, extra int) {
	for y := 0; y < c.Size[1]; y++ {
		for z := 0; z < c.Size[2]; z++ {
			for x := 0; x < c.Size[0]; x++ {
				have, want := cells[c.Index(x, y, z)], b.at(x, y, z)
				switch {
				case want != 0 && have == want:
					correct++
				case want != 0:
					missing++
				case have != 0:
					extra++
				}
			}
		}
	}
	return correct, missing, extra
}

// ---- the admin page (0.4.0 M21.24) ----

// AdminCanvas is a canvas as the admin page's Builds tab draws it.
type AdminCanvas struct {
	Name  string  `json:"name"`
	Size  [3]int  `json:"size"`
	Voxel float64 `json:"voxel"`
	// Colours are the palette, "#rrggbb" for colours 1, 2, ...
	Colours  []string `json:"colours"`
	Rev      uint32   `json:"rev"`
	Count    int      `json:"count"` // filled cells
	Faces    int      `json:"faces"`
	Everyone bool     `json:"everyone,omitempty"`
	Builders int      `json:"builders,omitempty"` // named builders, when not everyone
	Owner    string   `json:"owner,omitempty"`    // KeyID
	Label    string   `json:"label,omitempty"`
	Ghost    string   `json:"ghost,omitempty"`
	// Cells are run-length (EncodeCells), base64 in JSON.
	Cells []byte `json:"cells"`
}

// Colours is canvas name's palette ("#rrggbb" for colours 1, 2, ...), or
// nil if the space has no such canvas.
func (p *Program) Colours(name string) []string {
	def, ok := p.Public.Canvases[name]
	if !ok {
		return nil
	}
	var named string
	if json.Unmarshal(def.Palette, &named) == nil {
		return p.Public.Palettes[named]
	}
	var list []string
	_ = json.Unmarshal(def.Palette, &list)
	return list
}

// CanvasNames lists the space's canvases, sorted.
func (p *Program) CanvasNames() []string { return sortedKeys(p.Public.Canvases) }

// AdminCanvases lists the room's canvases now, sorted by name.
func (e *Engine) AdminCanvases() []AdminCanvas {
	out := make([]AdminCanvas, 0, len(e.canvases))
	for _, n := range sortedKeys(e.canvases) {
		cv := e.canvases[n]
		out = append(out, AdminCanvas{Name: n, Size: cv.def.Size, Voxel: cv.def.Voxel, Colours: e.p.Colours(n),
			Rev: cv.rev, Count: cv.count, Faces: cv.faces, Everyone: cv.everyone, Builders: len(cv.builders),
			Owner: cv.owner, Label: cv.label, Ghost: cv.ghost, Cells: EncodeCells(cv.cells)})
	}
	return out
}

// ClearCanvas empties a canvas, as canvas_clear does (a moderator's
// clear from the admin page); a saved canvas is saved empty.
func (e *Engine) ClearCanvas(name string) error {
	cv := e.canvases[name]
	if cv == nil {
		return fmt.Errorf("no canvas %q", name)
	}
	if cv.count == 0 {
		return nil
	}
	e.setCells(name, cv, make([]byte, len(cv.cells)))
	cv.saveDue = e.p.canvasSaved[name]
	return nil
}
