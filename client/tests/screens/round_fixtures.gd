class_name RoundFixtures
extends RefCounted
## Screen catalog states for a game's rounds as a visitor sees them (GameHud):
## who the room waits for, the countdown, the score bar with two and four teams
## and without any, and the results. ScreenFixtures.STATES lists them.

const TEAMS := [{name = "Red", color = "#e5484d"}, {name = "Blue", color = "#3e7bfa"}, {name = "Green", color = "#30a46c"},
	{name = "Yellow", color = "#f5a524"}]
## You are 1; the others have the names a room would show.
const PEOPLE := [{id = 1, name = "Ada", key = "k1"}, {id = 2, name = "Bo", key = "k2"}, {id = 3, name = "Cy", key = "k3"},
	{id = 4, name = "Dee-Dee Montgomery", key = "k4"}, {id = 5, name = "Eli", key = "k5"}]
## The room's clock, held.
const NOW_MS := 1_000_000

var f: ScreenFixtures


func _init(fixtures: ScreenFixtures) -> void:
	f = fixtures


## One person here and a round needs two.
func space_round_waiting() -> Node:
	return await _round({win = "most", players = 2}, 2, "waiting", 0, {1: {game_team = 1}})


## Two seconds before a round: the big number, and your team.
func space_round_countdown() -> Node:
	return await _round({win = "first", target = 20, players = 2}, 2, "starting", 2, _two())


## The start of a round: two teams, the clock, your team and how to win.
func space_round() -> Node:
	return await _round({win = "first", target = 50, players = 2}, 2, "playing", 72, _two(), {game_scores = [34, 41]})


## Four teams, a last life, the clock running out.
func space_round_teams() -> Node:
	var who := {}
	for i in 4:
		who[i + 1] = {game_team = i + 1, game_side = i + 1, game_lives = 1}
	return await _round({win = "most", players = 4, lives = 3}, 4, "playing", 8, who, {game_scores = [12, 8, 120, 31]}, false)


## A coin hunt without teams: your points, the clock, your place.
func space_round_solo() -> Node:
	return await _round({win = "first", target = 25, players = 1}, 0, "playing", 95, _solo(), {}, false)


## Your team won.
func space_round_won() -> Node:
	return await _round({win = "most", players = 2}, 2, "results", 6, _two(), {game_scores = [34, 41], game_winner = 2})


## Someone else won the coin hunt; you came fourth.
func space_round_lost() -> Node:
	return await _round({win = "first", target = 25, players = 1}, 0, "results", 6, _solo(), {game_winner = 4})


## You came in halfway a last-one-standing round.
func space_round_watching() -> Node:
	var who := _solo()
	who[1].game_side = 0
	return await _round({win = "last", players = 2, lives = 0}, 0, "playing", 40, who)


static func _two() -> Dictionary:
	return {1: {game_team = 2, game_side = 2, game_score = 7}, 2: {game_team = 1, game_side = 1, game_score = 34},
		3: {game_team = 2, game_side = 2, game_score = 34}}


static func _solo() -> Dictionary:
	return {1: {game_side = 1, game_score = 9}, 2: {game_side = 2, game_score = 14}, 3: {game_side = 3, game_score = 11},
		4: {game_side = 4, game_score = 25}, 5: {game_side = 5, game_score = 3}}


func _round(rules: Dictionary, teams: int, phase: String, left: int, who: Dictionary, vars := {}, tip := true) -> Node:
	var main := await f._space()
	var logic: SpaceLogic = main.effects.logic
	logic.presence.state = "joined"  # held: no room runs in the catalog
	logic.presence.people.welcome(1, PEOPLE.filter(func(u: Dictionary) -> bool: return who.has(u.id)))
	var model: GameModel = main.hud_controller.logic.game.model
	model.clock = func() -> int: return NOW_MS
	var game := {title = "Colour clash", round = rules}
	if teams > 0:
		game.merge({team = "game_team", teams = TEAMS.slice(0, teams)})
	logic.use(LogicDef.parse(JSON.stringify({format = "webspace-logic/1", game = game})))
	InputMode.current = InputMode.Kind.TOUCH if Ui.is_compact(main.get_viewport()) else InputMode.Kind.MOUSE
	var state := {game_phase = phase}
	state.merge(vars)
	logic.handle({type = "logic", full = true, vars = state, players = who,
		timers = {game_clock = {running = left > 0, end_ms = NOW_MS + left * 1000}}})
	if not tip:
		model.clock = func() -> int: return NOW_MS + int(GameModel.TIP_S * 1000.0)
		logic.handle({type = "logic", timers = {game_clock = {running = true,
			end_ms = NOW_MS + int((GameModel.TIP_S + left) * 1000.0)}}})
	model.refresh()
	await f._frames(10)
	return main
