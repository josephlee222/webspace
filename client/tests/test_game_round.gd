extends GutTest
## A game's rounds on screen: what GameModel makes of the room's variables in
## every kind of game (who it waits for, the countdown, scores, places, lives,
## who won), and that the score bar fits any width without cutting anything.

const TEAMS := [{"name": "Red", "color": "#e5484d"}, {"name": "Blue", "color": "#3e7bfa"}]

var logic: SpaceLogic
var model: GameModel
var now := 100_000


func before_each() -> void:
	Motion.reduce_motion = true
	now = 100_000


func after_each() -> void:
	Motion.reduce_motion = false


func test_logic_file_reads_a_game() -> void:
	var d := _def({"win": "first", "target": 20, "lives": 3, "seconds": 90, "players": 2, "start": "button"}, TEAMS)
	assert_eq(d.game.team, "game_team")
	assert_eq(d.game.teams[1].name, "Blue")
	assert_eq(d.game.teams[1].colour, Color("#3e7bfa"))
	assert_eq(d.game.round, {win = "first", target = 20.0, lives = 3, seconds = 90.0, players = 2, start = "button"})
	assert_eq(_def({"win": "most"}).game.round.start, "auto")
	assert_eq(LogicDef.parse('{"format": "webspace-logic/1"}').game, {}, "no game")
	# A space's file may say anything.
	d = LogicDef.parse(JSON.stringify({format = "webspace-logic/1", game = {team = "a b", teams = [{}, 3, {name = "x".repeat(99)}],
		round = {win = "luck"}}}))
	assert_eq(d.game.teams, [] as Array[Dictionary])
	assert_eq(d.game.round, {})
	assert_eq(d.problems.size(), 1)


func test_a_team_round_from_waiting_to_the_result() -> void:
	_use({"win": "first", "target": 5, "players": 2}, TEAMS)
	var wins := []
	model.won.connect(func(colours: PackedColorArray) -> void: wins.append(colours.size()))
	var ticks := [0]
	model.ticked.connect(func() -> void: ticks[0] += 1)
	_say({game_phase = "waiting"}, {1: {game_team = 1}})
	assert_eq(model.line, "Waiting for players · 1 of 2")
	assert_eq(model.bar.size(), 0)
	_say({game_phase = "starting"}, {2: {game_team = 2}}, 8)
	assert_eq(model.line, "The round starts in 8 · You are on Red")
	assert_eq(model.count, 0)
	for left in [3, 2, 1]:
		_wait_until(left)
		assert_eq(model.count, left, "the last seconds are the big number")
	assert_eq(ticks[0], 3)
	assert_eq(model.line, "You are on Red")
	_say({game_phase = "playing", game_scores = [0, 0]}, {1: {game_side = 1}, 2: {game_side = 2}}, 60)
	assert_eq(model.count, 0)
	assert_eq(model.line, "You are on Red · First to 5 points wins")
	assert_eq(_ids(), [&"team1", &"clock", &"team2"], "the clock sits between the teams")
	assert_eq(model.bar[1].value, "1:00")
	assert_true(model.bar[0].mine)
	assert_eq(model.bar[0].says, "Red: 0 points, your team")
	assert_ne(model.bar[0].icon, model.bar[2].icon, "a mark of its own, not just a colour")
	_wait_until(50)
	assert_eq(model.line, "", "the tip goes")
	_say({game_scores = [5, 2]}, {1: {game_score = 4}})
	assert_eq(model.bar[0].value, "5")
	_wait_until(9)
	assert_eq(model.bar[1].tone, &"warn", "the clock hurries")
	_say({game_phase = "results", game_winner = 1}, {}, 8)
	assert_eq(model.result.title, "Red wins")
	assert_eq(model.result.note, "That's your team · You scored 4 points")
	assert_eq(model.result.rows.map(func(r: Dictionary) -> String: return "%d %s %s" % [r.place, r.name, r.value]), ["1 Red 5", "2 Blue 2"])
	assert_eq(_ids(), [], "the result says it all, with the screen to itself")
	assert_eq(wins, [3], "confetti, once")
	_wait_until(4)
	assert_eq(wins, [3])
	_say({game_phase = "waiting"}, {}, 0)
	assert_eq(model.result, {})


func test_alone_everyone_has_points_and_a_place() -> void:
	_use({"win": "most", "players": 1, "lives": 3})
	_say({game_phase = "playing"}, {1: {game_side = 1, game_score = 7, game_lives = 1}, 2: {game_side = 2, game_score = 9},
		3: {game_side = 3, game_score = 7}, 4: {game_side = 0, game_score = 99}}, 30)
	assert_eq(_ids(), [&"mine", &"clock", &"place", &"lives"])
	assert_eq(model.bar[0].value, "7")
	assert_eq(model.bar[2].value, "#2", "shared with Cy; who only watches has no place")
	assert_eq(model.bar[2].says, "Place 2 of 3")
	assert_eq(model.bar[3].tone, &"danger", "the last life")
	assert_eq(model.line, "Most points wins")
	_say({}, {1: {game_side = 0, game_lives = 0}})
	assert_eq(model.line, "You're out. Watch the rest of the round")
	assert_eq(_ids(), [&"clock"])
	_say({game_phase = "results", game_winner = 2}, {1: {game_side = 1}}, 8)
	assert_eq(model.result.title, "Bo wins")
	assert_false(model.result.won)
	_say({game_winner = 1})
	assert_eq(model.result.title, "You win")
	assert_eq(model.result.rows[1].name, "You")


func test_together_and_last_one_standing() -> void:
	_use({"win": "together", "target": 30, "players": 1})
	_say({game_phase = "playing", game_total = 12}, {1: {game_side = 1}}, 30)
	assert_eq(model.bar[0].value, "12 of 30")
	assert_eq(model.line, "Get 30 points together")
	_say({game_phase = "results", game_winner = 0}, {}, 8)
	assert_eq(model.result.title, "Not this time")
	_say({game_phase = "playing"}, {}, 30)
	_say({game_phase = "results", game_winner = -2, game_total = 30}, {}, 8)
	assert_eq(model.result.title, "Everyone wins")
	assert_eq(model.result.note, "30 of 30 points together")
	assert_true(model.result.won)
	_use({"win": "last", "players": 2}, TEAMS)
	_say({game_phase = "playing"}, {1: {game_team = 1, game_side = 1}, 2: {game_team = 2, game_side = 2},
		3: {game_team = 2, game_side = 2}, 4: {game_team = 1, game_side = 0}}, 30)
	assert_eq([model.bar[0].value, model.bar[2].value], ["1", "2"], "how many are still in")
	assert_eq(model.line, "You are on Red · Last team standing wins")


func test_joining_at_the_result_does_not_celebrate() -> void:
	_use({"win": "together", "target": 30, "players": 1})
	watch_signals(model)
	_say({game_phase = "results", game_winner = -2}, {1: {game_side = 1}}, 5)
	assert_true(model.result.won)
	assert_signal_not_emitted(model, "won")


func test_a_start_button_and_a_room_that_went_away() -> void:
	_use({"win": "most", "players": 1, "start": "button"})
	_say({game_phase = "waiting"}, {1: {}})
	assert_eq(model.line, "Press the start button to play")
	logic.presence.state = "reconnecting"
	logic.live = false
	logic.changed.emit()
	assert_false(model.is_on(), "no clock that nobody keeps")
	assert_eq(model.line, "")


func test_the_bar_fits_any_width() -> void:
	var teams := TEAMS + [{"name": "Green", "color": "#30a46c"}, {"name": "Yellow", "color": "#f5a524"}]
	_use({"win": "most", "players": 1, "lives": 3}, teams)
	_say({game_phase = "playing", game_scores = [12, 8, 120, 31]}, {1: {game_team = 1, game_side = 1, game_lives = 2}}, 60)
	var bar := GameBar.new()
	add_child_autofree(bar)
	bar.show_bar(model.bar)
	var chip := func(id: StringName) -> ScrimChip: return bar._chips[id]
	assert_eq(chip.call(&"team2").text, "Blue")
	var wide := bar.get_combined_minimum_size()
	for step: float in [wide.x - 1.0, 330.0, 200.0]:
		bar.room = step
		assert_lte(bar.get_combined_minimum_size().x, step, "fits %d" % step)
		assert_eq(chip.call(&"team2").text, "", "the mark and the score say it")
		assert_eq(chip.call(&"team3").value, "120")
	assert_eq(bar._rows.map(func(r: Control) -> bool: return r.visible), [true, true, true])
	assert_eq(chip.call(&"team1").accessibility_name, "Red: 12 points, your team")
	bar.room = wide.x
	assert_eq(chip.call(&"team2").text, "Blue", "and back")
	assert_eq(bar.get_combined_minimum_size(), wide)


func test_the_bar_goes_level_with_the_buttons_when_it_fits() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(860, 400)
	add_child_autofree(vp)
	var layout := HudLayout.new()
	vp.add_child(layout)
	var top := B.hbox(&"", [_box(200, 40)])
	layout.register(top, HudLayout.Slot.TOP)
	var bar := _box(300, 32)
	layout.register(bar, HudLayout.Slot.GAME)
	var stats := _box(320, 30)
	layout.register(stats, HudLayout.Slot.STATS)
	await wait_process_frames(4)
	assert_almost_eq(bar.position, Vector2(280, 8), Vector2.ONE, "in the middle of the row")
	assert_almost_eq(layout.slot(HudLayout.Slot.STATS).position.y, 56.0, 1.0)
	(top.get_child(0) as Control).custom_minimum_size.x = 300
	await wait_process_frames(4)
	layout.queue_arrange()
	await wait_process_frames(2)
	assert_almost_eq(bar.position, Vector2(280, 56), Vector2.ONE, "under a long title")
	assert_almost_eq(layout.slot(HudLayout.Slot.STATS).position.y, 96.0, 1.0, "the stats make room")
	bar.custom_minimum_size.x = 220
	layout.queue_arrange()
	await wait_process_frames(2)
	assert_almost_eq(bar.position, Vector2(320, 56), Vector2.ONE, "a little narrower: it stays put")
	bar.custom_minimum_size.x = 100
	layout.queue_arrange()
	await wait_process_frames(2)
	assert_almost_eq(bar.position, Vector2(380, 8), Vector2.ONE, "plenty of room: back up")
	bar.visible = false
	var result := _box(400, 330)
	layout.register(result, HudLayout.Slot.CENTRE)
	await wait_process_frames(3)
	assert_almost_eq(result.position, Vector2(230, 56), Vector2.ONE, "a tall result keeps clear of the buttons")


# --- helpers --------------------------------------------------------------------

func _box(w: float, h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(w, h)
	return c


func _def(round: Dictionary, teams := []) -> LogicDef:
	var game := {title = "Test", round = round}
	if not teams.is_empty():
		game.merge({team = "game_team", teams = teams})
	return LogicDef.parse(JSON.stringify({format = "webspace-logic/1", game = game}))


## A room with a game in it: you are Ada (1), with Bo (2) and Cy (3).
func _use(round: Dictionary, teams := []) -> void:
	logic = SpaceLogic.new()
	add_child_autofree(logic)
	logic.presence = PresenceSync.new()
	add_child_autofree(logic.presence)
	logic.presence.state = "joined"
	logic.presence.people.your_id = 1
	model = GameModel.new()
	model.name_of = func(id: int) -> String: return ["", "Ada", "Bo", "Cy", "Dee"][id]
	model.attach(logic)
	model.clock = func() -> int: return now
	logic.use(_def(round, teams))
	logic.handle({type = "logic", full = true})


## The room says something, with the round's clock at `left` seconds (-1: as it
## was, 0: stopped).
func _say(vars: Dictionary, players := {}, left := -1) -> void:
	var e := {type = "logic", vars = vars, players = players}
	if left >= 0:
		e.timers = {game_clock = {running = left > 0, end_ms = now + left * 1000}}
	logic.handle(e)
	model.refresh()


## Time goes by until `left` seconds are on the clock.
func _wait_until(left: int) -> void:
	now = int(logic.timers.game_clock.end_ms) - left * 1000
	model.refresh()


func _ids() -> Array:
	return model.bar.map(func(c: Dictionary) -> StringName: return c.id)
