package logic

import (
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"slices"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// Games with teams and rounds (docs/game-rules.md). A game's rules are
// ordinary rules: the voxel builder writes them from a source's "game". What
// is here is what those rules need from the engine: the part of logic.json
// apps read to show the game, and the few things that would take rules many
// actions a player (starting over, even teams).

// Game is logic.json's game: what apps show of it. Teams colour avatars and
// name tags by the player variable Team, a number from 1 (0: no team).
type Game struct {
	Title string     `json:"title,omitempty"`
	Team  string     `json:"team,omitempty"`
	Teams []GameTeam `json:"teams,omitempty"`
	Round *GameRound `json:"round,omitempty"`
}

// GameTeam is one team's name and colour.
type GameTeam struct {
	Name  string `json:"name"`
	Color string `json:"color"`
}

// GameRound is how a round is played: who wins (contract.GameWins), the score
// to reach (first, together), lives (0: none), its length and how many
// players it needs, and what starts it. The rules keep the variables in roundVars and
// roundPlayerVars and the timer roundTimer, which apps read for the clock,
// the scores and the result.
type GameRound struct {
	Win     string  `json:"win"`
	Target  int     `json:"target,omitempty"`
	Lives   int     `json:"lives,omitempty"`
	Seconds float64 `json:"seconds"`
	Players int     `json:"players"`
	Start   string  `json:"start,omitempty"` // contract.GameStarts; "": auto
}

// What a space with a game.round keeps, all public.
var (
	roundVars       = []string{"game_phase", "game_scores", "game_winner", "game_says"}
	roundPlayerVars = []string{"game_side", "game_score"}
	roundTimer      = "game_clock"
)

func checkGame(p *Public, file string, ps *problems) {
	g := p.Game
	if g == nil {
		return
	}
	label := file + ": game"
	if len([]rune(g.Title)) > contract.MaxGameTitle {
		ps.addf("%s.title is longer than %d characters", label, contract.MaxGameTitle)
	}
	if len(g.Teams) > contract.MaxGameTeams || len(g.Teams) == 1 {
		ps.addf("%s.teams lists 2 to %d teams", label, contract.MaxGameTeams)
	}
	if (len(g.Teams) > 0) != (g.Team != "") {
		ps.addf("%s: teams needs team, the player variable that holds a player's team, and the other way round", label)
	}
	for i, t := range g.Teams {
		if n := len([]rune(t.Name)); n < 1 || n > contract.MaxTeamName {
			ps.addf("%s.teams[%d].name must be 1 to %d characters", label, i, contract.MaxTeamName)
		}
		if !isColour(t.Color) {
			ps.addf("%s.teams[%d].color %q must be #rrggbb", label, i, t.Color)
		}
	}
	r := g.Round
	if r == nil {
		return
	}
	if r.Start != "" && !slices.Contains(contract.GameStarts, r.Start) {
		ps.addf("%s.round.start %q is not one of %v", label, r.Start, contract.GameStarts)
	}
	if !slices.Contains(contract.GameWins, r.Win) {
		ps.addf("%s.round.win %q is not one of %v", label, r.Win, contract.GameWins)
	}
	if !finite(r.Seconds) || r.Seconds < contract.MinRoundSeconds || r.Seconds > contract.MaxRoundSeconds {
		ps.addf("%s.round.seconds must be %g to %g", label, contract.MinRoundSeconds, contract.MaxRoundSeconds)
	}
	if r.Target < 0 || r.Lives < 0 || r.Players < 1 {
		ps.addf("%s.round: target and lives can't be below 0, and players is at least 1", label)
	}
}

// checkGameVars: the rules keep what the app reads for logic.json's game.
func (p *Program) checkGameVars(file string, ps *problems) {
	g := p.Public.Game
	if g == nil {
		return
	}
	pvar := func(n string) {
		if i, ok := p.pvarIndex[n]; !ok || p.pvars[i].private {
			ps.addf("%s: game needs %q in player_vars of rules.json", file, n)
		}
	}
	if g.Team != "" {
		pvar(g.Team)
	}
	if g.Round == nil {
		return
	}
	for _, n := range roundPlayerVars {
		pvar(n)
	}
	for _, n := range roundVars {
		if i, ok := p.varIndex[n]; !ok || p.vars[i].private {
			ps.addf("%s: game.round needs %q in vars of rules.json", file, n)
		}
	}
	if _, ok := p.timerIndex[roundTimer]; !ok {
		ps.addf("%s: game.round needs the timer %q in rules.json", file, roundTimer)
	}
}

// addGameFuncs adds player_values('side') and player_values('side', 'ring').
func addGameFuncs(m map[string]*expr.Func) {
	m["player_values"] = &expr.Func{Min: 1, Max: 2, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		e := env.(*scope).e
		i, err := pvarArg(e, a[0], "player_values")
		if err != nil {
			return expr.Value{}, err
		}
		zone := -1
		if len(a) == 2 {
			n, ok := a[1].Text()
			if zone = e.zoneIndex(n); !ok || zone < 0 {
				return expr.Value{}, fmt.Errorf("player_values(): no zone %q", n)
			}
		}
		var out []expr.Value
		for _, pl := range e.players {
			if zone < 0 || pl.zones&(1<<zone) != 0 {
				out = addValue(out, pl.vars[i])
			}
		}
		if len(out) > contract.MaxListItems {
			out = out[:contract.MaxListItems]
		}
		return expr.ListValue(out), nil
	}}
}

// checkReset makes sure every name reset lists is there.
func (c *compiler) checkReset(label string, a *action) {
	for _, n := range a.names {
		_, v := c.p.varIndex[n]
		_, pv := c.p.pvarIndex[n]
		_, set := c.p.Public.Sets[n]
		switch {
		case a.who != nil && !pv:
			c.ps.addf("%s: reset with who takes player variables, and %q is not one", label, n)
		case !v && !pv && !set:
			c.ps.addf("%s: reset: %q is not a variable, a player variable or a set", label, n)
		}
	}
}

// reset runs {"reset": ["score", "coins"]}: variables, everyone's player
// variables (or with who, one player's) and prop sets go back to how they
// start. One action however many players there are, so a full room can start a
// new round in one tick.
func (s *scope) reset(a *action) error {
	e := s.e
	players := e.players
	if a.who != nil {
		pl, err := s.target(a.who)
		if err != nil || pl == nil {
			return err
		}
		players = []*player{pl}
	}
	for _, n := range a.names {
		if i, ok := e.p.varIndex[n]; ok {
			if err := s.setVar(i, e.p.vars[i].init); err != nil {
				return err
			}
		} else if i, ok := e.p.pvarIndex[n]; ok {
			for _, pl := range players {
				if err := s.setPlayerVar(pl, i, e.p.pvars[i].init); err != nil {
					return err
				}
			}
		} else if items, ok := e.sets[n]; ok {
			for i := range items {
				if start := e.startItem(n, i); items[i] != start {
					items[i] = start
					e.markItem(n, i)
					e.untouch(n, i)
				}
			}
			if err := e.saveSet(n); err != nil {
				return err
			}
		}
	}
	return nil
}

// splitPlayers runs {"split_players": "team", "into": 2}: every player's
// variable becomes a number from 1 to into, as even as it goes, and as many
// players as possible keep the one they have. With who, only that player gets
// one: the smallest group.
func (s *scope) splitPlayers(a *action) error {
	e := s.e
	f, err := s.num(a.val, 0)
	if err != nil {
		return err
	}
	if f != math.Trunc(f) || f < 1 || f > contract.MaxListItems {
		return errors.New("split_players: into must be a whole number from 1")
	}
	into := int(f)
	v := e.p.pvarIndex[a.name]
	groupOf := func(pl *player) int { // from 0; -1 for none
		n, ok := pl.vars[v].Num()
		if !ok || n < 1 || n > float64(into) || n != math.Trunc(n) {
			return -1
		}
		return int(n) - 1
	}
	size := make([]int, into)
	smallest := func() int {
		best := 0
		for g := range size {
			if size[g] < size[best] {
				best = g
			}
		}
		return best
	}
	put := func(pl *player, g int) error {
		size[g]++
		return s.setPlayerVar(pl, v, expr.NumValue(float64(g+1)))
	}
	if a.who != nil {
		pl, err := s.target(a.who)
		if err != nil || pl == nil {
			return err
		}
		for _, other := range e.players {
			if g := groupOf(other); g >= 0 && other != pl {
				size[g]++
			}
		}
		return put(pl, smallest())
	}
	// The biggest groups keep the odd players, so the fewest people move.
	order := make([]int, into)
	for g := range order {
		order[g] = g
	}
	for _, pl := range e.players {
		if g := groupOf(pl); g >= 0 {
			size[g]++
		}
	}
	slices.SortStableFunc(order, func(x, y int) int { return size[y] - size[x] })
	room := make([]int, into)
	for k, g := range order {
		room[g] = len(e.players) / into
		if k < len(e.players)%into {
			room[g]++
		}
	}
	clear(size)
	var left []*player
	for _, pl := range e.players {
		if g := groupOf(pl); g >= 0 && size[g] < room[g] {
			size[g]++
		} else {
			left = append(left, pl)
		}
	}
	for _, pl := range left {
		for g := range room {
			if size[g] < room[g] {
				if err := put(pl, g); err != nil {
					return err
				}
				break
			}
		}
	}
	return nil
}

// nameList reads an action's list of names from its JSON.
func nameList(raw json.RawMessage) ([]string, error) {
	var out []string
	if err := json.Unmarshal(raw, &out); err != nil || len(out) == 0 {
		return nil, errors.New("must list at least one name")
	}
	return out, nil
}
