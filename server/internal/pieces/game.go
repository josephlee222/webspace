package pieces

import (
	"fmt"
	"regexp"
	"slices"
	"strconv"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pyjson"
)

// A source's "game" (docs/game-rules.md): teams, rounds, who wins, counters
// and When/If/Then rules. checkGame reads and checks it; addGame turns it into
// ordinary space rules: the round itself is the part library/shared/round.json,
// and each rule's lines come from steps.json like a button's.

// GameMinApp is the oldest app that shows a game's rounds and teams.
const GameMinApp = "0.5.0"

var (
	gameKeys    = []string{"title", "teams", "round", "win", "lives", "keep_wins", "counters", "rules"}
	teamKeys    = []string{"name", "colour"}
	roundKeys   = []string{"seconds", "players", "start", "wait"}
	winKeys     = []string{"by", "target"}
	counterKeys = []string{"name", "title", "icon", "each", "start", "show"}
	ruleKeys    = []string{"when", "if", "then"}
	reIcon      = regexp.MustCompile(`^[a-z0-9-]{1,40}$`)
	reTeam      = regexp.MustCompile(`^team[1-9]$`)

	// defaultTeamColours are what team pieces show without a game.
	defaultTeamColours = []string{"#e5484d", "#3e7bfa", "#30a46c", "#f5a524"}
)

type team struct{ name, colour string }

type counter struct {
	name, title, icon string
	each, show        bool
	start             int
}

type gameRule struct {
	when      *pyjson.Object
	ifs, then []any
}

// game is a checked "game", with the defaults filled in.
type game struct {
	title         string
	teams         []team
	seconds       any
	players, wait int
	start         string
	win           string
	target, lives int
	keepWins      bool
	counters      []counter
	rules         []gameRule
}

func (g *game) counter(name string) *counter {
	for i := range g.counters {
		if g.counters[i].name == name {
			return &g.counters[i]
		}
	}
	return nil
}

func section(o *pyjson.Object, k, w string, keys []string) (*pyjson.Object, error) {
	v, ok := o.Get(k)
	if !ok {
		return pyjson.NewObject(), nil
	}
	s, _ := v.(*pyjson.Object)
	if s == nil {
		return nil, errf("%s.%s must be an object", w, k)
	}
	if u := unknownKey(s, keys); u != "" {
		return nil, errf("%s.%s: unknown key %s", w, k, pyjson.ReprString(u))
	}
	return s, nil
}

func whole(o *pyjson.Object, k, w string, lo, hi, def int) (int, error) {
	v, ok := o.Get(k)
	if !ok {
		return def, nil
	}
	n, isI := v.(pyjson.Int)
	if !isI || int(n) < lo || int(n) > hi {
		return 0, errf("%s.%s is a whole number from %d to %d", w, k, lo, hi)
	}
	return int(n), nil
}

func yesNo(o *pyjson.Object, k, w string, def bool) (bool, error) {
	v, ok := o.Get(k)
	if !ok {
		return def, nil
	}
	b, isB := v.(bool)
	if !isB {
		return false, errf("%s.%s is true or false", w, k)
	}
	return b, nil
}

func short(o *pyjson.Object, k, w string, lo, hi int, def string) (string, error) {
	v, ok := o.Get(k)
	if !ok {
		v = def
	}
	s, isS := v.(string)
	if n := len([]rune(s)); !isS || n < lo || n > hi {
		return "", errf("%s.%s is text of %d to %d characters", w, k, lo, hi)
	}
	return s, nil
}

func listOf(o *pyjson.Object, k, w, what string, most int) ([]any, error) {
	v, ok := o.Get(k)
	if !ok {
		return nil, nil
	}
	l, isL := v.([]any)
	if !isL || len(l) > most {
		return nil, errf("%s.%s lists at most %d %s", w, k, most, what)
	}
	return l, nil
}

// parseGame reads doc's "game", or nil without one. Its rules are checked by
// checkRules, once the pieces they name are known.
func parseGame(doc *pyjson.Object) (*game, error) {
	v, ok := doc.Get("game")
	if !ok {
		return nil, nil
	}
	o, _ := v.(*pyjson.Object)
	if o == nil {
		return nil, errf("game must be an object")
	}
	if k := unknownKey(o, gameKeys); k != "" {
		return nil, errf("game: unknown key %s", pyjson.ReprString(k))
	}
	g := &game{}
	var err error
	if g.title, err = short(o, "title", "game", 0, contract.MaxGameTitle, ""); err != nil {
		return nil, err
	}
	if err := g.parseTeams(o); err != nil {
		return nil, err
	}
	if err := g.parseRound(o); err != nil {
		return nil, err
	}
	if err := g.parseCounters(o); err != nil {
		return nil, err
	}
	rules, err := listOf(o, "rules", "game", "rules", contract.MaxGameRules)
	if err != nil {
		return nil, err
	}
	for i, rv := range rules {
		w := fmt.Sprintf("game.rules[%d]", i)
		r, _ := rv.(*pyjson.Object)
		if r == nil || unknownKey(r, ruleKeys) != "" {
			return nil, errf("%s is {\"when\", \"if\", \"then\"}", w)
		}
		when, _ := get(r, "when").(*pyjson.Object)
		if when == nil {
			return nil, errf("%s.when says what starts the rule: {\"on\": \"round_start\"}", w)
		}
		ifs, err := listOf(r, "if", w, "lines", contract.MaxPieceIfs)
		if err != nil {
			return nil, err
		}
		then, err := listOf(r, "then", w, "lines", contract.MaxPieceSteps)
		if err != nil {
			return nil, err
		}
		if len(then) == 0 {
			return nil, errf("%s.then is empty: say what happens", w)
		}
		g.rules = append(g.rules, gameRule{when, ifs, then})
	}
	return g, nil
}

func (g *game) parseTeams(o *pyjson.Object) error {
	teams, err := listOf(o, "teams", "game", "teams", contract.MaxGameTeams)
	if err != nil {
		return err
	}
	if len(teams) == 1 {
		return errf("game.teams lists 2 to %d teams, or none for everyone on their own", contract.MaxGameTeams)
	}
	for i, tv := range teams {
		w := fmt.Sprintf("game.teams[%d]", i)
		t, _ := tv.(*pyjson.Object)
		if t == nil || unknownKey(t, teamKeys) != "" || !reColour.MatchString(strOf(get(t, "colour"))) {
			return errf("%s is {\"name\", \"colour\"}, the colour as \"#rrggbb\"", w)
		}
		name, err := short(t, "name", w, 1, contract.MaxTeamName, "")
		if err != nil {
			return err
		}
		if slices.ContainsFunc(g.teams, func(t team) bool { return strings.EqualFold(t.name, name) }) {
			return errf("%s.name %s is used twice", w, pyjson.ReprString(name))
		}
		g.teams = append(g.teams, team{name, strOf(get(t, "colour"))})
	}
	return nil
}

func (g *game) parseRound(o *pyjson.Object) error {
	r, err := section(o, "round", "game", roundKeys)
	if err != nil {
		return err
	}
	g.seconds = pyjson.Int(180)
	if v, ok := r.Get("seconds"); ok {
		g.seconds = v
	}
	if f, _ := pyjson.Number(g.seconds); !isNum(g.seconds) || f < contract.MinRoundSeconds || f > contract.MaxRoundSeconds {
		return errf("game.round.seconds is %g to %g", contract.MinRoundSeconds, contract.MaxRoundSeconds)
	}
	if g.players, err = whole(r, "players", "game.round", 1, contract.MaxGamePlayers, max(1, len(g.teams))); err != nil {
		return err
	}
	if g.wait, err = whole(r, "wait", "game.round", 0, contract.MaxRoundWait, 10); err != nil {
		return err
	}
	g.start = "auto"
	if v, ok := r.Get("start"); ok {
		g.start = strOf(v)
	}
	if !slices.Contains(contract.GameStarts, g.start) {
		return errf("game.round.start is one of %s", strings.Join(contract.GameStarts, ", "))
	}
	win, err := section(o, "win", "game", winKeys)
	if err != nil {
		return err
	}
	g.win = "most"
	if v, ok := win.Get("by"); ok {
		g.win = strOf(v)
	}
	if !slices.Contains(contract.GameWins, g.win) {
		return errf("game.win.by is one of %s", strings.Join(contract.GameWins, ", "))
	}
	if g.target, err = whole(win, "target", "game.win", 1, contract.MaxGameTarget, 0); err != nil {
		return err
	}
	if to := g.win == "first" || g.win == "together"; to != (g.target > 0) {
		if to {
			return errf("game.win.target: say which score to reach")
		}
		return errf("game.win.target is for \"first\" and \"together\"")
	}
	def := 0
	if g.win == "last" {
		def = 3
	}
	if g.lives, err = whole(o, "lives", "game", 0, contract.MaxGameLives, def); err != nil {
		return err
	}
	if g.win == "last" && g.lives == 0 {
		return errf("game.lives: the last one standing needs at least 1 life")
	}
	g.keepWins, err = yesNo(o, "keep_wins", "game", false)
	return err
}

func (g *game) parseCounters(o *pyjson.Object) error {
	counters, err := listOf(o, "counters", "game", "counters", contract.MaxGameCounters)
	if err != nil {
		return err
	}
	shown := 0
	for i, cv := range counters {
		w := fmt.Sprintf("game.counters[%d]", i)
		o, _ := cv.(*pyjson.Object)
		if o == nil || unknownKey(o, counterKeys) != "" {
			return errf("%s has %s", w, strings.Join(counterKeys, ", "))
		}
		c := counter{name: strOf(get(o, "name")), icon: "star"}
		if !reLogicName.MatchString(c.name) || len(c.name) > contract.MaxPieceName || g.counter(c.name) != nil {
			return errf("%s.name is new: letters, digits and _, starting with a letter, at most %d long", w, contract.MaxPieceName)
		}
		if c.title, err = short(o, "title", w, 1, contract.MaxHudLabel, c.name); err != nil {
			return err
		}
		if v, ok := o.Get("icon"); ok {
			if c.icon = strOf(v); !reIcon.MatchString(c.icon) {
				return errf("%s.icon is an icon name such as key", w)
			}
		}
		if c.each, err = yesNo(o, "each", w, false); err != nil {
			return err
		}
		if c.show, err = yesNo(o, "show", w, true); err != nil {
			return err
		}
		if c.start, err = whole(o, "start", w, -contract.MaxGameTarget, contract.MaxGameTarget, 0); err != nil {
			return err
		}
		if c.show {
			shown++
		}
		g.counters = append(g.counters, c)
	}
	if shown > contract.MaxHud {
		return errf("game.counters: at most %d can show at the top of the screen (\"show\": false hides one)", contract.MaxHud)
	}
	return nil
}

// roles are who a line can be for where it stands.
type roles struct {
	player bool // somebody did it
	team   bool // a team is known: theirs, the only one in a zone, the one that scored
}

// checkRules checks every rule's lines against the pieces, teams and counters.
func (l *Library) checkRules(g *game, c *ctx) error {
	for i, r := range g.rules {
		w := fmt.Sprintf("game.rules[%d]", i)
		def, err := l.checkLine(l.Whens, "on", r.when, w+".when", c, roles{})
		if err != nil {
			return err
		}
		ro := roles{player: get(def, "player") == true}
		ro.team = ro.player || get(def, "side") == true
		if err := l.checkLines(r.ifs, r.then, w, w+".then", c, ro); err != nil {
			return err
		}
	}
	return nil
}

// checkLines checks a rule's or an event's If and Then lines.
func (l *Library) checkLines(ifs, then []any, w, wThen string, c *ctx, ro roles) error {
	finds := 0
	for j, line := range ifs {
		def, _ := get(l.Ifs, strOf(get(asObject(line), "is"))).(*pyjson.Object)
		if def != nil && def.Has("side") {
			finds++
			ro.team = true
			if finds > 1 {
				return errf("%s.if[%d]: only one If line can look for the only team in a zone", w, j)
			}
		}
	}
	for j, line := range ifs {
		if _, err := l.checkLine(l.Ifs, "is", line, fmt.Sprintf("%s.if[%d]", w, j), c, ro); err != nil {
			return err
		}
	}
	for j, line := range then {
		if _, err := l.checkLine(l.Steps, "do", line, fmt.Sprintf("%s[%d]", wThen, j), c, ro); err != nil {
			return err
		}
	}
	return nil
}

// checkPickup: what a pick-up gives has to be there to give.
func checkPickup(g *game, s *pyjson.Object, w string) error {
	switch {
	case get(s, "gives") == "counter" && get(s, "counter") == "":
		return errf("%s.settings.counter: pick a counter", w)
	case get(s, "gives") == "life" && g.lives == 0:
		return errf("%s.settings.gives: the game has no lives (game.lives)", w)
	}
	return nil
}

func asObject(v any) *pyjson.Object { o, _ := v.(*pyjson.Object); return o }

// checkLine checks one When, If or Then line against its definition: key is
// the field that names it (on, is or do).
func (l *Library) checkLine(defs *pyjson.Object, key string, line any, w string, c *ctx, ro roles) (*pyjson.Object, error) {
	o := asObject(line)
	kind, isStr := get(o, key).(string)
	def := asObject(get(defs, kind))
	if def == nil || !isStr {
		return nil, errf("%s.%s is one of %s", w, key, strings.Join(defs.Keys(), ", "))
	}
	known := []string{key}
	if key == "is" {
		known = append(known, "not")
		if v, ok := o.Get("not"); ok {
			if _, isB := v.(bool); !isB {
				return nil, errf("%s.not is true or false", w)
			}
		}
	}
	fields := objList(get(def, "fields"))
	var names []string
	for _, f := range fields {
		names = append(names, strOf(get(asObject(f), "name")))
	}
	if k := unknownKey(o, known, names); k != "" {
		return nil, errf("%s: unknown key %s", w, pyjson.ReprString(k))
	}
	if get(def, "player") == true && key != "on" && !ro.player {
		return nil, errf("%s: %s needs a visitor, and nobody is there when this happens", w, kind)
	}
	if c != nil {
		switch {
		case get(def, "game") == true && c.game == nil:
			return nil, errf("%s: %s is for a game (add \"game\" to voxspace.json)", w, kind)
		case get(def, "teams") == true && len(c.game.teams) == 0:
			return nil, errf("%s: %s is for a game with teams", w, kind)
		case get(def, "lives") == true && c.game.lives == 0:
			return nil, errf("%s: %s is for a game with lives (game.lives)", w, kind)
		}
		cc := *c
		cc.roles = ro
		c = &cc
	}
	for i, name := range names {
		f := asObject(fields[i])
		v, ok := o.Get(name)
		if !ok {
			if get(f, "optional") == true {
				continue
			}
			return nil, errf("%s.%s is required", w, name)
		}
		if _, err := l.value(f, v, w+"."+name, c, false); err != nil {
			return nil, err
		}
	}
	return def, nil
}

// who checks a who or team setting: a line's choices, where teams stands for
// team1 to team4.
func (l *Library) who(p *pyjson.Object, v any, w string, c *ctx) error {
	s, _ := v.(string)
	if s == "" && get(p, "optional") == true {
		return nil
	}
	choices := strList(get(p, "choices"))
	if get(p, "type") == "team" {
		choices = []string{"teams"}
	}
	n := 0
	if reTeam.MatchString(s) && slices.Contains(choices, "teams") {
		n = int(s[4] - '0')
	} else if s == "teams" || !slices.Contains(choices, s) {
		return errf("%s is one of %s", w, strings.ReplaceAll(strings.Join(choices, ", "), "teams", "team1, team2 (and so on)"))
	}
	if c == nil {
		return nil
	}
	switch {
	case n > 0 && (c.game == nil || n > len(c.game.teams)):
		return errf("%s: the game has no %s", w, s)
	case s == "player" && !c.roles.player:
		return errf("%s: nobody did this, so it can't be for \"player\" (try \"team\" or \"everyone\")", w)
	case s == "team" && c.game == nil:
		return errf("%s: \"team\" is for a game (add \"game\" to voxspace.json)", w)
	case s == "team" && !c.roles.team:
		return errf("%s: no team is known here (add an If line: only one team is in a zone)", w)
	}
	return nil
}

func (g *game) strings(f func(t team) string) []any {
	out := []any{}
	for _, t := range g.teams {
		out = append(out, f(t))
	}
	return out
}

// sideOf is the current player's side as an expression: their team, or
// without teams their own id.
func (g *game) sideOf() string {
	if len(g.teams) > 0 {
		return "player.game_team"
	}
	return "player.id"
}

// startsOf lists each team's start points (one list without teams): the
// team's own, else those for any team, else home.
func (g *game) startsOf(entries []entry, home string) []any {
	n := max(1, len(g.teams))
	own := make([][]any, n)
	var open []any
	for _, en := range entries {
		if get(en.piece, "kind") != "team_start" {
			continue
		}
		name := get(en.piece, "name")
		t := strOf(get(en.settings, "team"))
		if t == "any" || len(g.teams) == 0 {
			open = append(open, name)
		} else if k, _ := strconv.Atoi(strings.TrimPrefix(t, "team")); k >= 1 && k <= n {
			own[k-1] = append(own[k-1], name)
		}
	}
	out := make([]any, n)
	for k := range out {
		switch {
		case len(own[k]) > 0:
			out[k] = own[k]
		case len(open) > 0:
			out[k] = clone(open)
		default:
			out[k] = []any{home}
		}
	}
	return out
}

// env is what the shared parts fill in.
func (g *game) env(entries []entry, home string) env {
	names := g.strings(func(t team) string { return t.name })
	zeros := make([]any, len(g.teams))
	logicTeams := make([]any, len(g.teams))
	for i, t := range g.teams {
		zeros[i] = pyjson.Int(0)
		logicTeams[i] = pyjson.NewObject("name", t.name, "color", t.colour)
	}
	joins := []any{"game_side", "game_score", "game_lives", "game_was", "back_spot"}
	round := []any{"game_scores", "game_total", "game_score", "game_lives", "game_was", "back_spot"}
	for _, c := range g.counters {
		round = append(round, "count_"+c.name)
		if c.each {
			joins = append(joins, "count_"+c.name)
		}
	}
	for _, en := range entries {
		if get(en.piece, "kind") == "pickup" {
			round = append(round, get(en.piece, "name"))
		}
	}
	reach, reachTeam, over := "", "", "len(player_values('game_side')) == 0"
	switch {
	case g.win == "first" && len(g.teams) > 0:
		reach = fmt.Sprintf("max(game_scores) >= %d", g.target)
		reachTeam = reach
	case g.win == "first":
		reach = fmt.Sprintf("player.game_score >= %d", g.target)
	case g.win == "together":
		reach = fmt.Sprintf("game_total >= %d", g.target)
		reachTeam = reach
	case g.win == "last":
		over = "len(player_values('game_side')) <= min(1, game_sides - 1)"
	}
	startOf := "0"
	if len(g.teams) > 0 {
		startOf = "player.game_team - 1"
	}
	return env{
		"title": g.title, "names": names, "zeros": zeros, "logic_teams": logicTeams,
		"win": g.win, "target": pyjson.Int(g.target), "lives": pyjson.Int(g.lives), "seconds": g.seconds,
		"players": pyjson.Int(g.players), "wait": pyjson.Int(g.wait), "start": g.start, "keep_wins": g.keepWins,
		"starts": g.startsOf(entries, home), "start_of": startOf, "side_of": g.sideOf(), "team_of": g.sideOf(),
		"join_resets": joins, "round_resets": round, "reach": reach, "reach_team": reachTeam, "over": over,
		"solo_scores": len(g.teams) == 0 && (g.win == "most" || g.win == "first"),
	}
}

// parts are the game's builds: the round, the counters and each rule.
func (l *Library) gameParts(g *game, x *expander, entries []entry, home string) ([]any, error) {
	round, err := x.value(get(l.Shared["round"], "build"), x.base.with().merge(g.env(entries, home)))
	if err != nil {
		return nil, err
	}
	vars, each, hud := pyjson.NewObject(), pyjson.NewObject(), []any{}
	for _, c := range g.counters {
		into, scope := vars, "vars"
		if c.each {
			into, scope = each, "me"
		}
		into.Set("count_"+c.name, pyjson.Int(c.start))
		if c.show {
			hud = append(hud, pyjson.NewObject("icon", c.icon, "label", c.title, "value", scope+".count_"+c.name))
		}
	}
	parts := []any{round, pyjson.NewObject("logic", pyjson.NewObject("hud", hud),
		"rules", pyjson.NewObject("vars", vars, "player_vars", each))}
	rules := []any{}
	for i, r := range g.rules {
		out, err := x.rule(fmt.Sprintf("game_r%d", i+1), r)
		if err != nil {
			return nil, err
		}
		rules = append(rules, out...)
	}
	return append(parts, pyjson.NewObject("rules", pyjson.NewObject("rules", rules))), nil
}

func (e env) merge(o env) env {
	for k, v := range o {
		e[k] = v
	}
	return e
}

// lineEnv is a line's fields as its definition reads them: the setting
// itself, and what the engine calls it (a who's side, score and players, a
// team's number, a counter's variable).
func (x *expander) lineEnv(def, line *pyjson.Object, player bool) env {
	sub := x.base.with("owner", x.name, "player", player)
	for _, fv := range objList(get(def, "fields")) {
		f := asObject(fv)
		name := strOf(get(f, "name"))
		v, ok := line.Get(name)
		if !ok {
			v = get(f, "default")
		}
		sub[name] = v
		s, _ := v.(string)
		switch get(f, "type") {
		case "team":
			sub[name+"_n"] = teamNumber(s)
		case "counter":
			if c := x.game.counter(s); c != nil {
				id := "count_" + c.name
				sub[name+"_var"], sub[name+"_each"], sub[name+"_value"] = id, c.each, id
				if c.each {
					sub[name+"_value"] = "player." + id
				}
			}
		case "who":
			sub.addWho(name, s, x.game)
		}
	}
	return sub
}

func teamNumber(s string) pyjson.Int {
	n, _ := strconv.Atoi(strings.TrimPrefix(s, "team"))
	return pyjson.Int(n)
}

func (e env) addWho(name, s string, g *game) {
	side, cond, score := "0", "true", "0"
	switch {
	case s == "player":
		side, score = "player.game_side", "player.game_score"
	case s == "team":
		side = "game_who"
		if g != nil {
			cond, score = g.sideOf()+" == game_who", "game_scores[game_who - 1]"
			if len(g.teams) == 0 {
				score = "player.game_score"
			}
		}
	case s == "score":
		side = "-1"
	case reTeam.MatchString(s):
		n := teamNumber(s)
		side = strconv.Itoa(int(n))
		cond, score = "player.game_team == "+side, fmt.Sprintf("game_scores[%d]", n-1)
	}
	e[name+"_side"], e[name+"_if"], e[name+"_score"] = side, cond, score
}

// usesTeam: a line is for "team", so game_who must hold which.
func usesTeam(lines ...[]any) bool {
	for _, l := range lines {
		for _, v := range l {
			if o := asObject(v); o != nil && get(o, "who") == "team" {
				return true
			}
		}
	}
	return false
}

// lines are an event's If and Then lines as actions: before finds the team
// they are about, cond is every If line in one expression ("" without any).
func (x *expander) lines(ifs, then []any, player bool, side string) (before []any, cond string, do []any, err error) {
	var tests []string
	for _, line := range ifs {
		o := asObject(line)
		def := asObject(get(x.lib.Ifs, strOf(get(o, "is"))))
		sub := x.lineEnv(def, o, player)
		vals := asObject(get(def, "values"))
		for _, k := range vals.Keys() {
			if sub[k], err = x.value(get(vals, k), sub); err != nil {
				return nil, "", nil, err
			}
		}
		if s, ok := get(def, "side").(string); ok {
			v, err := x.str(s, sub)
			if err != nil {
				return nil, "", nil, err
			}
			side = strOf(v)
		}
		v, err := x.str(strOf(get(def, "test")), sub)
		if err != nil {
			return nil, "", nil, err
		}
		t := strOf(v)
		if get(o, "not") == true {
			t = "not (" + t + ")"
		}
		tests = append(tests, t)
	}
	if side == "" && player && x.game != nil && usesTeam(ifs, then) {
		side = x.game.sideOf()
	}
	if side != "" {
		before = []any{pyjson.NewObject("set", "game_who", "to", side)}
	}
	do = []any{}
	for _, line := range then {
		o := asObject(line)
		def := asObject(get(x.lib.Steps, strOf(get(o, "do"))))
		sub := x.lineEnv(def, o, player)
		out, err := x.list(objList(get(def, "do")), sub)
		if err != nil {
			return nil, "", nil, err
		}
		do = append(do, out...)
		if err := x.also(def, sub); err != nil {
			return nil, "", nil, err
		}
	}
	return before, strings.Join(tests, " and "), do, nil
}

// also keeps what a line's definition builds besides its actions (a sound's
// file, a timer).
func (x *expander) also(def *pyjson.Object, e env) error {
	b, ok := def.Get("build")
	if !ok {
		return nil
	}
	part, err := x.value(b, e)
	if err == nil {
		x.extra = append(x.extra, part)
	}
	return err
}

// block is lines as one list of actions, for a piece's event.
func (x *expander) block(ifs, then []any, player bool, side string) ([]any, error) {
	before, cond, do, err := x.lines(ifs, then, player, side)
	if err != nil {
		return nil, err
	}
	if cond != "" {
		do = []any{pyjson.NewObject("if", cond, "then", do)}
	}
	return append(before, do...), nil
}

// rule is one of the game's rules as space rules.
func (x *expander) rule(id string, r gameRule) ([]any, error) {
	def := asObject(get(x.lib.Whens, strOf(get(r.when, "on"))))
	player := get(def, "player") == true
	e := x.lineEnv(def, r.when, player)
	e["rule"] = id
	made, err := x.list(objList(get(def, "rules")), e)
	if err != nil {
		return nil, err
	}
	if err := x.also(def, e); err != nil {
		return nil, err
	}
	var out []any
	for _, m := range made {
		ru := asObject(m)
		do := objList(get(ru, "do"))
		ru.Delete("do")
		side := strOf(get(ru, "side"))
		ru.Delete("side")
		lines := get(ru, "then") != false
		ru.Delete("then")
		if lines {
			more, err := x.block(r.ifs, r.then, player, side)
			if err != nil {
				return nil, err
			}
			do = append(do, more...)
		}
		ru.Set("do", do)
		out = append(out, ru)
	}
	return out, nil
}
