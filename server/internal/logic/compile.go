package logic

import (
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"math"
	"path"
	"regexp"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
	"github.com/josephlee222/webspace/server/internal/logic/nav"
)

// Events rules can listen for, with the filter fields each one takes.
var eventFilters = map[string][]string{
	"room.start":   nil,
	"player.join":  nil,
	"player.leave": nil,
	"zone.enter":   {"zone"},
	"zone.exit":    {"zone"},
	"touch":        {"target"},
	"interact":     {"target"},
	"pane.button":  {"pane", "button"},
	"timer.done":   {"timer"},
	"state.enter":  {"machine", "state"},
	"state.exit":   {"machine", "state"},
	"var.changed":  {"var"},
	"emit":         {"name"},
	"npc.arrived":  {"npc"},
	"npc.near":     {"npc"},
	"npc.far":      {"npc"},
	// Build canvases: once per canvas and builder per tick.
	"canvas.changed": {"canvas"},
}

// eventFields are the names expressions may read under event.
var eventFields = map[string]bool{
	"name": true, "who": true, "value": true, "old": true, "target": true, "zone": true,
	"pane": true, "button": true, "timer": true, "machine": true, "state": true, "from": true, "var": true,
	"key": true, "first": true, "away": true, "npc": true, "index": true,
	"canvas": true, "placed": true, "erased": true, "count": true,
}

// Program is a checked logic.json plus logic/rules.json, ready to run in any
// number of rooms. It is never changed after Load.
type Program struct {
	Public *Public

	vars       []varDef // room variables, public and private, by name
	varIndex   map[string]int
	pvars      []varDef // player variables, public and private, by name
	pvarIndex  map[string]int
	data       map[string]expr.Value
	timers     []string
	timerIndex map[string]int
	keep       time.Duration
	timerSaved []bool            // by timer index
	setSaved   map[string]bool   // prop sets named in saved (their items)
	zone       *time.Location    // time_zone
	keepDays   int               // saved_keep_days
	renames    map[string]string // saved_renames: old name -> new name
	machines   []*machine
	machineIdx map[string]*machine
	rules      []*rule
	byEvent    map[string][]*rule
	zones      []zoneDef
	touch      []touchDef
	emits      map[string]bool // custom events some rule listens for
	procs      map[string]*proc
	nav        *nav.Graph // nil: NPCs walk straight
	// Build canvases: what Load worked out for each, the space's
	// blueprints by path, and the canvases named in saved.
	canvases    map[string]*canvasProg
	blueprints  map[string]*blueprint
	canvasSaved map[string]bool
	// canvasRuled: canvases some action names by plain text, or "*" when
	// one names a canvas with a {{template}} (CanvasNotes).
	canvasRuled map[string]bool
}

type varDef struct {
	name    string
	init    expr.Value
	private bool
	saved   bool // kept between visits and restarts (rules "saved")
}

// proc is a compiled proc.
type proc struct {
	name   string
	args   []string
	player bool
	do     []*action
}

type machine struct {
	name    string
	initial string
	states  map[string]*stateDef
}

type stateDef struct {
	enter, exit []*action
}

type zoneDef struct {
	name     string
	min, max [3]float64
	round    bool
}

type rule struct {
	loc     string
	when    string
	filters map[string]string // filter field -> value
	cond    *expr.Expr
	do      []*action
}

// HasRules reports whether the program has a rules file (else it only
// describes parts that never change).
func (p *Program) HasRules() bool { return p.varIndex != nil }

// HasTimer reports whether logic/rules.json declares the timer `name`.
func (p *Program) HasTimer(name string) bool {
	_, ok := p.timerIndex[name]
	return ok
}

// problems collects what is wrong with the files.
type problems struct{ list []string }

func (ps *problems) addf(format string, args ...any) {
	ps.list = append(ps.list, fmt.Sprintf(format, args...))
}

// Load reads logic.json (publicPath, relative to fsys) and, when present,
// logic/rules.json and its data files. It returns every problem it finds;
// the Program is nil when there are any.
func Load(fsys fs.FS, publicPath string) (*Program, []string) {
	ps := &problems{}
	var pub *Public
	if publicPath != "" {
		data, err := readFile(fsys, publicPath)
		if err != nil {
			ps.addf("%s: %v", publicPath, err)
		} else if pub, err = ParsePublic(data); err != nil {
			ps.addf("%s: %v", publicPath, err)
		}
	}
	rulesPath := RulesDir + "/" + RulesFile
	var rules *Rules
	if data, err := readFile(fsys, rulesPath); err == nil {
		if rules, err = ParseRules(data); err != nil {
			ps.addf("%s: %v", rulesPath, err)
		}
		if publicPath == "" {
			ps.addf("%s exists but space.json has no \"logic\" file", rulesPath)
		}
	} else if !isNotExist(err) {
		ps.addf("%s: %v", rulesPath, err)
	}
	if rules != nil && len(ps.list) == 0 {
		rules = includeRules(fsys, rules, ps)
	}
	if len(ps.list) > 0 {
		return nil, ps.list
	}
	if pub == nil {
		pub = &Public{Format: PublicFormat}
	}
	p := &Program{Public: pub}
	checkPublic(pub, publicPath, ps)
	p.loadNav(fsys, publicPath, ps)
	p.loadCanvases(fsys, publicPath, ps)
	if rules != nil {
		p.compileRules(fsys, rules, ps)
	}
	p.checkHudTimers(publicPath, ps)
	p.checkGameVars(publicPath, ps)
	if len(ps.list) > 0 {
		return nil, ps.list
	}
	return p, nil
}

// LoadBytes builds a Program from file contents (tests and tools).
// files maps paths such as "logic/questions.json" to their bytes.
func LoadBytes(public, rules []byte, files map[string][]byte) (*Program, []string) {
	m := memFS{}
	for k, v := range files {
		m[k] = v
	}
	pubPath := ""
	if public != nil {
		pubPath = "logic.json"
		m[pubPath] = public
	}
	if rules != nil {
		m[RulesDir+"/"+RulesFile] = rules
	}
	return Load(m, pubPath)
}

// readFile reads a logic file, capped at contract.MaxLogicFileBytes. A missing file's
// error reads the same on every OS.
func readFile(fsys fs.FS, name string) ([]byte, error) {
	f, err := fsys.Open(name)
	if err != nil {
		if isNotExist(err) {
			return nil, errNotFound
		}
		return nil, err
	}
	defer f.Close()
	buf := make([]byte, contract.MaxLogicFileBytes+1)
	n := 0
	for n < len(buf) {
		k, err := f.Read(buf[n:])
		n += k
		if err != nil {
			break
		}
	}
	if n > contract.MaxLogicFileBytes {
		return nil, fmt.Errorf("larger than %d bytes", contract.MaxLogicFileBytes)
	}
	return buf[:n], nil
}

var errNotFound = fmt.Errorf("file not found: %w", fs.ErrNotExist)

func isNotExist(err error) bool { return errors.Is(err, fs.ErrNotExist) }

func sortedKeys[V any](m map[string]V) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

func checkName(ps *problems, label, name string) bool {
	if !nameRE.MatchString(name) {
		ps.addf("%s: name %q must be letters, digits and _, starting with a letter or _, at most 32 long", label, name)
		return false
	}
	return true
}

func checkNodes(ps *problems, label string, nodes []string, required bool) {
	if required && len(nodes) == 0 {
		ps.addf("%s.nodes is empty", label)
	}
	if len(nodes) > contract.MaxEntryNodes {
		ps.addf("%s.nodes has more than %d entries", label, contract.MaxEntryNodes)
	}
	for i, n := range nodes {
		if n == "" || len(n) > 128 {
			ps.addf("%s.nodes[%d] must be a scene node name", label, i)
		}
	}
}

func finite(vs ...float64) bool {
	for _, v := range vs {
		if math.IsNaN(v) || math.IsInf(v, 0) {
			return false
		}
	}
	return true
}

func checkPublic(p *Public, file string, ps *problems) {
	counts := map[string]int{"things": len(p.Things), "lights": len(p.Lights), "zones": len(p.Zones),
		"interactables": len(p.Interactables), "panes": len(p.Panes), "sounds": len(p.Sounds), "portals": len(p.Portals)}
	for _, k := range sortedKeys(counts) {
		if counts[k] > contract.MaxLogicEntries {
			ps.addf("%s: more than %d %s", file, contract.MaxLogicEntries, k)
		}
	}
	for _, n := range sortedKeys(p.Things) {
		label := file + ": things." + n
		checkName(ps, label, n)
		checkNodes(ps, label, p.Things[n].Nodes, true)
	}
	for _, n := range sortedKeys(p.Lights) {
		label := file + ": lights." + n
		l := p.Lights[n]
		checkName(ps, label, n)
		checkNodes(ps, label, l.Nodes, true)
		if l.Color != "" && !isColour(l.Color) {
			ps.addf("%s.color %q must be #rrggbb", label, l.Color)
		}
		if l.Energy != nil && (*l.Energy < 0 || *l.Energy > 100) {
			ps.addf("%s.energy must be 0 to 100", label)
		}
	}
	for _, n := range sortedKeys(p.Portals) {
		label := file + ": portals." + n
		checkName(ps, label, n)
		if node := p.Portals[n].Node; len(node) > 128 {
			ps.addf("%s.node must be a scene node name", label)
		}
	}
	for _, n := range sortedKeys(p.Zones) {
		label := file + ": zones." + n
		checkName(ps, label, n)
		b := p.Zones[n].Box
		for k := 0; k < 3; k++ {
			if !finite(b[0][k], b[1][k]) || !(b[0][k] < b[1][k]) {
				ps.addf("%s.box: min must be below max on every axis", label)
				break
			}
		}
	}
	for _, n := range sortedKeys(p.Interactables) {
		label := file + ": interactables." + n
		it := p.Interactables[n]
		checkName(ps, label, n)
		if !finite(it.At[:]...) {
			ps.addf("%s.at must be numbers", label)
		}
		if it.Range < 0 || it.Range > contract.MaxInteractRange {
			ps.addf("%s.range must be 0 to %g m", label, contract.MaxInteractRange)
		}
		if len([]rune(it.Prompt)) > contract.MaxPromptLen {
			ps.addf("%s.prompt is longer than %d characters", label, contract.MaxPromptLen)
		}
		checkNodes(ps, label, it.Nodes, false)
	}
	if len(p.Panes) > MaxPanes {
		ps.addf("%s: more than %d panes", file, MaxPanes)
	}
	for _, n := range sortedKeys(p.Panes) {
		label := file + ": panes." + n
		checkName(ps, label, n)
		pn := p.Panes[n]
		if pn.Document != "" {
			checkRelative(ps, label+".document", pn.Document)
		}
		if !slices.Contains(contract.PaneDisplays, pn.Style) {
			ps.addf("%s.style %q must be \"dialogue\" or left out", label, pn.Style)
		}
		if _, ok := p.Npcs[pn.Npc]; pn.Npc != "" && !ok {
			ps.addf("%s.npc %q is not an NPC in npcs", label, pn.Npc)
		}
	}
	for _, n := range sortedKeys(p.Sounds) {
		label := file + ": sounds." + n
		s := p.Sounds[n]
		checkName(ps, label, n)
		checkRelative(ps, label+".file", s.File)
		if s.Volume < 0 || s.Volume > 1 {
			ps.addf("%s.volume must be 0 to 1", label)
		}
	}
	checkNpcs(p, file, ps)
	checkSets(p, file, ps)
	checkGame(p, file, ps)
	checkHud(p, file, ps)
	if p.MinApp != "" && !versionRE.MatchString(p.MinApp) {
		ps.addf("%s: min_app %q must be a version such as 0.3.0", file, p.MinApp)
	}
}

var versionRE = regexp.MustCompile(`^` + contract.VersionPattern + `$`)

// checkRelative requires a plain relative path inside the space that is not
// under the server-only logic/ folder.
func checkRelative(ps *problems, label, p string) {
	clean := path.Clean(p)
	switch {
	case p == "" || strings.Contains(p, "://") || strings.HasPrefix(p, "/") || strings.Contains(p, "\\"):
		ps.addf("%s %q must be a relative path inside the space", label, p)
	case clean == ".." || strings.HasPrefix(clean, "../"):
		ps.addf("%s %q leaves the space folder", label, p)
	case clean == RulesDir || strings.HasPrefix(strings.ToLower(clean), RulesDir+"/"):
		ps.addf("%s %q is in the server-only logic/ folder, which apps cannot download", label, p)
	}
}

func isColour(s string) bool {
	if len(s) != 7 || s[0] != '#' {
		return false
	}
	for _, c := range s[1:] {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f' || c >= 'A' && c <= 'F') {
			return false
		}
	}
	return true
}

var valueLimits = expr.Limits{Text: contract.MaxTextBytes, Items: contract.MaxListItems, Depth: MaxValueDepth}

func (p *Program) compileRules(fsys fs.FS, r *Rules, ps *problems) {
	const file = "logic/rules.json"
	p.varIndex = map[string]int{}
	p.pvarIndex = map[string]int{}
	addVars := func(section string, m map[string]any, private bool, into *[]varDef, index map[string]int) {
		for _, n := range sortedKeys(m) {
			label := file + ": " + section + "." + n
			if !checkName(ps, label, n) {
				continue
			}
			if reserved[n] {
				ps.addf("%s: %q is a reserved word", label, n)
				continue
			}
			if _, dup := index[n]; dup {
				ps.addf("%s: %q is declared twice", label, n)
				continue
			}
			v, err := expr.FromJSON(m[n], valueLimits)
			if err != nil {
				ps.addf("%s: %v", label, err)
				continue
			}
			if v.Kind() == expr.Null {
				ps.addf("%s: starting value must be a number, true/false, text, a list or a map", label)
				continue
			}
			index[n] = len(*into)
			*into = append(*into, varDef{name: n, init: v, private: private})
		}
	}
	addVars("vars", r.Vars, false, &p.vars, p.varIndex)
	addVars("private", r.Private, true, &p.vars, p.varIndex)
	addVars("player_vars", r.PlayerVars, false, &p.pvars, p.pvarIndex)
	addVars("private_player_vars", r.PrivatePlayerVars, true, &p.pvars, p.pvarIndex)
	for _, n := range []string{"id", "name", "key"} {
		if _, ok := p.pvarIndex[n]; ok {
			ps.addf("%s: player variable %q clashes with player.%s", file, n, n)
		}
	}
	size := 0
	for _, v := range p.vars {
		size += len(v.name) + v.init.Size()
	}
	if size > MaxVarBytes {
		ps.addf("%s: starting variables use %d bytes, more than %d", file, size, MaxVarBytes)
	}

	p.data = map[string]expr.Value{}
	if len(r.Data) > contract.MaxDataFiles {
		ps.addf("%s: more than %d data files", file, contract.MaxDataFiles)
	}
	for _, n := range sortedKeys(r.Data) {
		label := file + ": data." + n
		if !checkName(ps, label, n) {
			continue
		}
		name := r.Data[n]
		if name != path.Base(name) || !strings.HasSuffix(name, ".json") || name == RulesFile || strings.HasPrefix(name, ".") {
			ps.addf("%s: %q must be a .json file name in logic/ (not rules.json)", label, name)
			continue
		}
		raw, err := readFile(fsys, RulesDir+"/"+name)
		if err != nil {
			ps.addf("%s: logic/%s: %v", label, name, err)
			continue
		}
		var x any
		if err := json.Unmarshal(raw, &x); err != nil {
			ps.addf("%s: logic/%s: invalid JSON: %v", label, name, err)
			continue
		}
		v, err := expr.FromJSON(x, expr.Limits{Text: contract.MaxTextBytes, Items: MaxDataItems, Depth: 8})
		if err != nil {
			ps.addf("%s: logic/%s: %v", label, name, err)
			continue
		}
		p.data[n] = v
	}

	p.timerIndex = map[string]int{}
	if len(r.Timers) > contract.MaxTimers {
		ps.addf("%s: more than %d timers", file, contract.MaxTimers)
	}
	for i, n := range r.Timers {
		label := fmt.Sprintf("%s: timers[%d]", file, i)
		if !checkName(ps, label, n) {
			continue
		}
		if _, dup := p.timerIndex[n]; dup {
			ps.addf("%s: %q is declared twice", label, n)
			continue
		}
		p.timerIndex[n] = len(p.timers)
		p.timers = append(p.timers, n)
	}
	p.timerSaved = make([]bool, len(p.timers))
	p.zone = time.UTC
	if r.TimeZone != "" {
		loc, err := time.LoadLocation(r.TimeZone)
		if err != nil || r.TimeZone == "Local" {
			ps.addf("%s: time_zone %q is not a time zone name like \"Asia/Singapore\"", file, r.TimeZone)
		} else {
			p.zone = loc
		}
	}

	p.keep = time.Duration(DefaultKeepSecs * float64(time.Second))
	if k := r.KeepPlayersSeconds; k != nil {
		if *k < 0 || *k > contract.MaxKeepSeconds {
			ps.addf("%s: keep_players_seconds must be 0 to %g", file, contract.MaxKeepSeconds)
		}
		p.keep = time.Duration(*k * float64(time.Second))
	}
	p.compileSaved(r, ps)

	for _, n := range sortedKeys(p.Public.Zones) {
		z := p.Public.Zones[n]
		p.zones = append(p.zones, zoneDef{name: n, min: z.Box[0], max: z.Box[1], round: z.Round})
	}
	p.compileTouch()

	// Machines: names first, so actions can refer to any state.
	p.machineIdx = map[string]*machine{}
	if len(r.Machines) > contract.MaxMachines {
		ps.addf("%s: more than %d machines", file, contract.MaxMachines)
	}
	for _, n := range sortedKeys(r.Machines) {
		label := file + ": machines." + n
		if !checkName(ps, label, n) {
			continue
		}
		md := r.Machines[n]
		m := &machine{name: n, initial: md.Initial, states: map[string]*stateDef{}}
		if len(md.States) == 0 {
			ps.addf("%s.states is empty", label)
		}
		if len(md.States) > contract.MaxMachineStates {
			ps.addf("%s: more than %d states", label, contract.MaxMachineStates)
		}
		for _, s := range sortedKeys(md.States) {
			if checkName(ps, label+".states."+s, s) {
				m.states[s] = &stateDef{}
			}
		}
		if _, ok := m.states[md.Initial]; !ok {
			ps.addf("%s.initial %q is not one of its states", label, md.Initial)
		}
		p.machines = append(p.machines, m)
		p.machineIdx[n] = m
	}

	// Custom events that rules listen for, so emit can check its names.
	p.emits = map[string]bool{}
	for _, ru := range r.Rules {
		if ru.When == "emit" && ru.Name != "" {
			p.emits[ru.Name] = true
		}
	}

	c := &compiler{p: p, ps: ps, calls: map[string][]string{}}
	c.compileProcs(file, r)
	for _, m := range p.machines {
		md := r.Machines[m.name]
		for _, s := range sortedKeys(md.States) {
			sd := m.states[s]
			if sd == nil {
				continue
			}
			label := fmt.Sprintf("%s: machines.%s.states.%s", file, m.name, s)
			ctx := ctxInfo{player: false}
			sd.enter = c.actions(label+".on_enter", md.States[s].OnEnter, ctx)
			sd.exit = c.actions(label+".on_exit", md.States[s].OnExit, ctx)
			if c.count > contract.MaxRuleActions*4 {
				ps.addf("%s: more than %d actions", label, contract.MaxRuleActions*4)
			}
			c.count = 0
		}
	}

	if len(r.Rules) > contract.MaxRules {
		ps.addf("%s: more than %d rules", file, contract.MaxRules)
		return
	}
	p.byEvent = map[string][]*rule{}
	for i, ru := range r.Rules {
		label := fmt.Sprintf("%s: rules[%d]", file, i)
		cr := c.rule(label, ru)
		if cr == nil {
			continue
		}
		p.rules = append(p.rules, cr)
		p.byEvent[cr.when] = append(p.byEvent[cr.when], cr)
	}
}

// ctxInfo is what an action list can rely on.
type ctxInfo struct {
	player bool            // a current player exists (event.who or each_player)
	proc   string          // the proc being compiled ("" outside procs)
	args   map[string]bool // its arguments (arg.<name>)
}

type compiler struct {
	p     *Program
	ps    *problems
	count int                 // actions in the rule being compiled
	calls map[string][]string // proc -> the procs it calls
}

func (c *compiler) rule(label string, ru Rule) *rule {
	filters, ok := eventFilters[ru.When]
	if !ok {
		c.ps.addf("%s.when %q is not an event (%s)", label, ru.When, strings.Join(sortedKeys(eventFilters), ", "))
		return nil
	}
	set := map[string]string{"target": ru.Target, "zone": ru.Zone, "pane": ru.Pane, "button": ru.Button,
		"timer": ru.Timer, "machine": ru.Machine, "state": ru.State, "var": ru.Var, "name": ru.Name,
		"npc": ru.Npc, "canvas": ru.Canvas}
	out := &rule{loc: label, when: ru.When, filters: map[string]string{}}
	allowed := map[string]bool{}
	for _, f := range filters {
		allowed[f] = true
	}
	for _, f := range sortedKeys(set) {
		v := set[f]
		if v == "" {
			continue
		}
		if !allowed[f] {
			c.ps.addf("%s: %q does not apply to %s", label, f, ru.When)
			continue
		}
		out.filters[f] = v
	}
	pub := c.p.Public
	if v := out.filters["target"]; v != "" {
		_, set := pub.Sets[v]
		if ru.When == "touch" {
			if pub.Sets[v].Touch == 0 {
				c.ps.addf("%s.target %q is not a set with touch in logic.json", label, v)
			}
		} else if _, ok := pub.Interactables[v]; !ok && pub.Npcs[v].Prompt == "" && !set {
			c.ps.addf("%s.target %q is not an interactable, a set or an NPC with a prompt in logic.json", label, v)
		}
	}
	if v := out.filters["npc"]; v != "" {
		if _, ok := pub.Npcs[v]; !ok {
			c.ps.addf("%s.npc %q is not an NPC in logic.json", label, v)
		}
	}
	if v := out.filters["canvas"]; v != "" {
		if _, ok := pub.Canvases[v]; !ok {
			c.ps.addf("%s.canvas %q is not a canvas in logic.json", label, v)
		}
	}
	if v := out.filters["zone"]; v != "" {
		if _, ok := pub.Zones[v]; !ok {
			c.ps.addf("%s.zone %q is not a zone in logic.json", label, v)
		}
	}
	if v := out.filters["pane"]; v != "" {
		if _, ok := pub.Panes[v]; !ok {
			c.ps.addf("%s.pane %q is not a pane in logic.json", label, v)
		}
	}
	if v := out.filters["timer"]; v != "" {
		if _, ok := c.p.timerIndex[v]; !ok {
			c.ps.addf("%s.timer %q is not in timers", label, v)
		}
	}
	if v := out.filters["machine"]; v != "" || ru.State != "" {
		m := c.machineFor(label, v)
		if m != nil {
			out.filters["machine"] = m.name
			if s := ru.State; s != "" {
				if _, ok := m.states[s]; !ok {
					c.ps.addf("%s.state %q is not a state of %s", label, s, m.name)
				}
			}
		}
	}
	if v := out.filters["var"]; v != "" {
		_, room := c.p.varIndex[v]
		_, pl := c.p.pvarIndex[v]
		if !room && !pl {
			c.ps.addf("%s.var %q is not a variable", label, v)
		}
	}
	if ru.When == "emit" && ru.Name == "" {
		c.ps.addf("%s: emit rules need a name", label)
	}
	if ru.Name != "" {
		checkName(c.ps, label+".name", ru.Name)
	}
	ctx := ctxInfo{player: playerEvents[ru.When]}
	if v := out.filters["var"]; v != "" {
		_, pl := c.p.pvarIndex[v]
		ctx.player = pl
	}
	if ru.If != "" {
		out.cond = c.expr(label+".if", ru.If, ctx)
	}
	c.count = 0
	out.do = c.actions(label+".do", ru.Do, ctx)
	if c.count > contract.MaxRuleActions {
		c.ps.addf("%s: %d actions, more than %d", label, c.count, contract.MaxRuleActions)
	}
	if len(ru.Do) == 0 {
		c.ps.addf("%s.do is empty", label)
	}
	return out
}

// compileProcs compiles the procs (names first, so they may call each
// other) and refuses recursion and chains deeper than MaxCallDepth.
func (c *compiler) compileProcs(file string, r *Rules) {
	p, ps := c.p, c.ps
	p.procs = map[string]*proc{}
	if len(r.Procs) > contract.MaxProcs {
		ps.addf("%s: more than %d procs", file, contract.MaxProcs)
	}
	for _, n := range sortedKeys(r.Procs) {
		label := file + ": procs." + n
		if !checkName(ps, label, n) {
			continue
		}
		pd := r.Procs[n]
		if len(pd.Args) > contract.MaxProcArgs {
			ps.addf("%s: more than %d args", label, contract.MaxProcArgs)
		}
		seen := map[string]bool{}
		for _, a := range pd.Args {
			if checkName(ps, label+".args", a) && seen[a] {
				ps.addf("%s.args: %q twice", label, a)
			}
			seen[a] = true
		}
		p.procs[n] = &proc{name: n, args: pd.Args, player: pd.Player}
	}
	for _, n := range sortedKeys(p.procs) {
		pr, pd := p.procs[n], r.Procs[n]
		label := file + ": procs." + n
		args := map[string]bool{}
		for _, a := range pr.args {
			args[a] = true
		}
		c.count = 0
		pr.do = c.actions(label+".do", pd.Do, ctxInfo{player: pr.player, proc: n, args: args})
		if c.count > contract.MaxRuleActions {
			ps.addf("%s: %d actions, more than %d", label, c.count, contract.MaxRuleActions)
		}
		if len(pd.Do) == 0 {
			ps.addf("%s.do is empty", label)
		}
	}
	c.count = 0
	// Longest chain of calls from each proc; a proc met again on its own
	// chain is recursion (reported once).
	depth := map[string]int{}
	recursive := false
	var walk func(n string, path []string) int
	walk = func(n string, path []string) int {
		for _, x := range path {
			if x == n {
				if !recursive {
					ps.addf("%s: procs call themselves: %s", file, strings.Join(append(path, n), " -> "))
				}
				recursive = true
				return 0
			}
		}
		if d, ok := depth[n]; ok {
			return d
		}
		d := 1
		for _, callee := range c.calls[n] {
			d = max(d, 1+walk(callee, append(path, n)))
		}
		depth[n] = d
		return d
	}
	for _, n := range sortedKeys(p.procs) {
		if d := walk(n, nil); d > MaxCallDepth && !recursive {
			ps.addf("%s: procs.%s calls procs %d deep, more than %d", file, n, d, MaxCallDepth)
		}
	}
}

// playerEvents carry a player in event.who.
var playerEvents = map[string]bool{"player.join": true, "player.leave": true, "zone.enter": true,
	"zone.exit": true, "interact": true, "touch": true, "pane.button": true, "npc.near": true, "npc.far": true,
	"canvas.changed": true}

// machineFor resolves an action's or filter's machine name; it may be left
// out when the rules have one machine.
func (c *compiler) machineFor(label, name string) *machine {
	if name == "" {
		if len(c.p.machines) == 1 {
			return c.p.machines[0]
		}
		c.ps.addf("%s: name the machine (there are %d)", label, len(c.p.machines))
		return nil
	}
	m := c.p.machineIdx[name]
	if m == nil {
		c.ps.addf("%s: %q is not a machine", label, name)
	}
	return m
}

func (c *compiler) expr(label, src string, ctx ctxInfo) *expr.Expr {
	e, err := expr.Compile(src, allFuncs)
	if err != nil {
		c.ps.addf("%s: %q: %v", label, src, err)
		return nil
	}
	c.checkNames(label, e, ctx)
	return e
}

func (c *compiler) template(label, src string, ctx ctxInfo) *expr.Template {
	if len(src) > contract.MaxTextBytes {
		c.ps.addf("%s: longer than %d bytes", label, contract.MaxTextBytes)
		return nil
	}
	t, err := expr.CompileTemplate(src, allFuncs)
	if err != nil {
		c.ps.addf("%s: %q: %v", label, src, err)
		return nil
	}
	for _, e := range t.Exprs() {
		c.checkNames(label, e, ctx)
	}
	return t
}

// checkNames makes sure every name an expression reads exists, so typos
// show when the file loads instead of when a rule runs.
func (c *compiler) checkNames(label string, e *expr.Expr, ctx ctxInfo) {
	for _, path := range e.Names() {
		root := path[0]
		sub := ""
		if len(path) > 1 {
			sub = path[1]
		}
		var bad string
		switch root {
		case "event":
			if sub == "" || !eventFields[sub] {
				bad = "event fields are " + strings.Join(sortedKeys(eventFields), ", ")
			}
		case "player":
			_, isVar := c.p.pvarIndex[sub]
			switch {
			case !ctx.player:
				bad = "there is no current player here (use each_player, or a player event)"
			case sub != "id" && sub != "name" && sub != "key" && sub != "role" && !isVar:
				bad = fmt.Sprintf("%q is not a player variable", sub)
			}
		case "state":
			if c.p.machineIdx[sub] == nil {
				bad = fmt.Sprintf("%q is not a machine", sub)
			}
		case "room":
			if sub != "players" && sub != "time" {
				bad = "room fields are players, time"
			}
		case "data":
			if _, ok := c.p.data[sub]; !ok {
				bad = fmt.Sprintf("%q is not a data file", sub)
			}
		case "timer":
			bad = "use timer.left(name) or timer.running(name)"
		case "arg":
			switch {
			case ctx.args == nil:
				bad = "arg is only inside procs"
			case !ctx.args[sub]:
				bad = fmt.Sprintf("%q is not an argument of %s (args: %s)", sub, ctx.proc,
					strings.Join(sortedKeys(ctx.args), ", "))
			}
		default:
			if _, ok := c.p.varIndex[root]; !ok {
				bad = fmt.Sprintf("%q is not a variable", root)
			} else if len(path) > 1 {
				bad = "variables have no fields"
			}
		}
		if bad != "" {
			c.ps.addf("%s: %q: %s: %s", label, e.Source(), strings.Join(path, "."), bad)
		}
	}
}

// Summary is a one-line description for wsd validate.
func (p *Program) Summary() string {
	pub := p.Public
	s := fmt.Sprintf("%d things, %d lights, %d zones, %d interactables, %d panes, %d sounds",
		len(pub.Things), len(pub.Lights), len(pub.Zones), len(pub.Interactables), len(pub.Panes), len(pub.Sounds))
	if len(pub.Npcs) > 0 {
		s += fmt.Sprintf(", %d npcs", len(pub.Npcs))
	}
	if len(pub.Portals) > 0 {
		s += fmt.Sprintf(", %d portals", len(pub.Portals))
	}
	if len(pub.Canvases) > 0 {
		cells := 0
		for _, c := range pub.Canvases {
			cells += c.Cells()
		}
		s += fmt.Sprintf(", %d canvases (%d cells), %d blueprints", len(pub.Canvases), cells, len(p.blueprints))
	}
	if p.HasRules() {
		s += fmt.Sprintf("; %d rules, %d machines, %d timers, %d variables, %d player variables",
			len(p.rules), len(p.machines), len(p.timers), len(p.vars), len(p.pvars))
	} else {
		s += "; no rules"
	}
	return s
}
