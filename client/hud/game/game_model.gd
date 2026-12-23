class_name GameModel
extends ScreenModel
## What the screen shows of a game with rounds (logic.json's `game.round`,
## docs/game-rules.md), from the variables the room keeps: the chips of the score
## bar, the line under it, the big number of a countdown and the result. It
## wraps SpaceLogic so the views never touch it. The room says who won; the
## words are ours, so they come in the visitor's language.

## A round was won, by you or your team: `colours` for confetti (the team's, or
## none).
signal won(colours: PackedColorArray)
## A second went by in a countdown (the last ones before a round, and of it).
signal ticked

## How long the start of a round says which team you are on and how to win.
const TIP_S := 7.0
## The last seconds before a round are the big number.
const COUNT_S := 3
## The clock is in a hurry from here.
const HURRY_S := 10
## Rows of the result.
const PLACES := 3
## A game's sides that are no team or player (see round.json).
const NOBODY := 0
const EVERYONE := -2
## The bar's icons (a table, so the icon check sees them).
const CHIPS := {mine = {icon = &"star"}, total = {icon = &"trophy"}, left = {icon = &"users"},
	lives = {icon = &"heart"}, clock = {icon = &"timer"}, place = {icon = &"trophy"}}

## The bar from left to right: [{id: StringName, icon: StringName, colour: Color
## (ScrimChip.PLAIN: the text's), name: String (left out where space is short),
## value: String, mine: bool (your team), tone: StringName, says: String (for
## screen readers)}]. Empty: no bar.
var bar: Array[Dictionary] = []
## The line under the bar, "" for none.
var line := ""
## The big number, 0 for none.
var count := 0
## {} or {title: String, note: String, icon: StringName, colour: Color,
## won: bool, rows: [{place: int, icon, colour, name, value, mine}]}.
var result := {}
## The room's clock in unix milliseconds.
var clock := func() -> int: return 0
## SpaceLogic, and the name of person `id` as shown everywhere.
var logic: SpaceLogic
var name_of := func(id: int) -> String: return "#%d" % id

var _def := {}  # LogicDef.game
var _phase := ""
var _tip_until := 0
var _tip_side := 0


func attach(l: SpaceLogic) -> void:
	logic = l
	clock = logic.now_ms
	logic.changed.connect(refresh)
	logic.panes_changed.connect(func(_names: PackedStringArray) -> void: refresh())
	refresh()


## Rounds are played here and the room says how they go.
func is_on() -> bool:
	return not _def.is_empty()


## Works everything out again (the room's variables or the clock moved on).
func refresh() -> void:
	_def = {}
	if logic and logic.def and logic.status() in [SpaceLogic.Status.ON, SpaceLogic.Status.PAUSED]:
		_def = logic.def.game if not logic.def.game.get("round", {}).is_empty() else {}
	var was := [bar, line, count, result]
	var phase := String(logic.vars.get("game_phase", "waiting")) if is_on() else ""
	var before := _phase
	_phase = phase
	_note_side(before)
	bar = _bar()
	line = _line()
	count = _seconds() if phase == "starting" and _seconds() <= COUNT_S else 0
	result = _result() if phase == "results" else {}
	if was == [bar, line, count, result]:
		return
	notify_changed()
	if count > 0 and count != was[2] or phase == "playing" and before == "playing" and _seconds() <= COUNT_S \
			and _seconds() > 0 and bar != was[0] and _clock_moved(was[0]):
		ticked.emit()
	if phase == "results" and before == "playing" and result.won:
		won.emit(PackedColorArray([result.colour, result.colour.lightened(0.4), Color.WHITE])
			if _def.team != "" and _winner() > 0 else PackedColorArray())


# --- what the room says ------------------------------------------------------

func _me() -> Dictionary:
	return logic.my_vars()


func _side() -> int:
	return int(_me().get("game_side", 0))


func _team() -> int:
	return clampi(int(_me().get(_def.team, 0)), 0, _def.teams.size()) if _def.team != "" else 0


func _winner() -> int:
	return int(logic.vars.get("game_winner", NOBODY))


## Seconds left on the room's clock, as shown (rounded up).
func _seconds() -> int:
	var t: Dictionary = logic.timers.get("game_clock", {})
	return ceili(maxf(0.0, (int(t.get("end_ms", 0)) - int(clock.call())) / 1000.0)) if t.get("running", false) else 0


func _clock_moved(old: Array) -> bool:
	var shown := func(b: Array) -> String:
		for c: Dictionary in b:
			if c.id == &"clock":
				return c.value
		return ""
	return shown.call(old) != shown.call(bar)


## Everyone still in the round, by side: {side: how many}.
func _still_in() -> Dictionary:
	var out := {}
	for id: int in logic.players:
		var side := int((logic.players[id] as Dictionary).get("game_side", 0))
		if side != 0:
			out[side] = int(out.get(side, 0)) + 1
	return out


## [[score, id]...] of everyone in the round, best first.
func _ranking() -> Array:
	var out := []
	for id: int in logic.players:
		var p: Dictionary = logic.players[id]
		if int(p.get("game_side", 0)) != 0:
			out.append([float(p.get("game_score", 0)), id])
	out.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0] or a[0] == b[0] and a[1] < b[1])
	return out


## Your place in `ranking` (equal scores share one), 0 when you are not in it.
func _place(ranking: Array, id: int) -> int:
	var score := NAN
	for r: Array in ranking:
		if r[1] == id:
			score = r[0]
	return 0 if is_nan(score) else 1 + ranking.filter(func(r: Array) -> bool: return r[0] > score).size()


# --- the bar -------------------------------------------------------------------

func _bar() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _phase != "playing":  # the result says it all again, larger
		return out
	var round: Dictionary = _def.round
	var target := Text.number(round.target)
	var time := _clock()
	if round.win == "together":
		var total := Text.number(float(logic.vars.get("game_total", 0)))
		out.append(_chip(&"total", tr("%s of %s") % [total, target], tr("%s of %s points together") % [total, target]))
		out.append_array(time)
	elif _def.team != "":
		var scores: Array = logic.vars.get("game_scores", [])
		var left := _still_in()
		for i in _def.teams.size():
			var t: Dictionary = _def.teams[i]
			var last: bool = round.win == "last"
			var v := str(int(left.get(i + 1, 0))) if last else Text.number(float(scores[i]) if i < scores.size() else 0.0)
			var chip := _chip(&"team%d" % (i + 1), v, (tr("%s: %s still in") if last else tr("%s: %s points")) % [t.name, v])
			chip.merge({icon = TeamMark.icon(i + 1), colour = TeamMark.over_world(t.colour), name = t.name, mine = _team() == i + 1}, true)
			if chip.mine:
				chip.says = tr("%s, your team") % chip.says
			out.append(chip)
			if i == ceili(_def.teams.size() / 2.0) - 1:
				out.append_array(time)  # the clock sits between the sides
	elif round.win == "last":
		var left := _still_in().size()
		out.append(_chip(&"left", tr("%d left") % left, tr("%d still in") % left))
		out.append_array(time)
	else:
		var ranking := _ranking()
		if _side() != 0:
			var mine := Text.number(float(_me().get("game_score", 0)))
			var of := tr("%s of %s") % [mine, target] if round.win == "first" else mine
			out.append(_chip(&"mine", of, tr("Your points: %s") % of))
		out.append_array(time)
		if _side() != 0 and ranking.size() > 1:
			var place := _place(ranking, logic.presence.your_id)
			out.append(_chip(&"place", "#%d" % place, tr("Place %d of %d") % [place, ranking.size()]))
	if round.lives > 0 and _side() != 0:
		var lives := int(_me().get("game_lives", 0))
		var chip := _chip(&"lives", str(lives), tr_n("%d life left", "%d lives left", lives) % lives)
		if lives == 1:
			chip.tone = &"danger"
		out.append(chip)
	return out


func _chip(id: StringName, value: String, says: String) -> Dictionary:
	return {id = id, icon = CHIPS.get(id, {}).get("icon", &""), colour = ScrimChip.PLAIN, name = "", value = value,
		mine = false, tone = &"neutral", says = says}


## [the clock's chip].
func _clock() -> Array[Dictionary]:
	var left := _seconds()
	var chip := _chip(&"clock", PaneModel.countdown_text(left), tr("Time left: %s") % PaneModel.countdown_text(left))
	if left <= HURRY_S:
		chip.tone = &"warn"
	return [chip]


# --- the line ------------------------------------------------------------------

## Keeps when your side changed: the start of your round (or a move to another
## team) says which team you are on for a while.
func _note_side(before: String) -> void:
	var side := _side() if _phase == "playing" else 0
	if side != 0 and (side != _tip_side or before != "playing"):
		_tip_until = int(clock.call()) + int(TIP_S * 1000.0)
	_tip_side = side


func _line() -> String:
	match _phase:
		"waiting":
			var here := logic.players.size()
			var need: int = _def.round.players
			if here < need:
				return tr("Waiting for players · %d of %d") % [here, need]
			return tr("Press the start button to play") if _def.round.start == "button" else ""
		"starting":
			if _seconds() <= COUNT_S:
				return _on_team()
			var starts := tr("The round starts in %d") % _seconds()
			return "%s · %s" % [starts, _on_team()] if _on_team() != "" else starts
		"playing":
			if _side() == 0:
				return tr("You're out. Watch the rest of the round") if _out() else tr("You're watching this round")
			if int(clock.call()) < _tip_until:
				return "%s · %s" % [_on_team(), how_to_win()] if _on_team() != "" else how_to_win()
	return ""


func _on_team() -> String:
	return tr("You are on %s") % _def.teams[_team() - 1].name if _team() > 0 else ""


## You played this round and lost your last life.
func _out() -> bool:
	return _def.round.lives > 0 and int(_me().get("game_lives", 0)) == 0


## "First to 20 points wins".
func how_to_win() -> String:
	var points := int(_def.round.target)
	match _def.round.win:
		"first":
			return tr_n("First to %d point wins", "First to %d points wins", points) % points
		"last":
			return tr("Last team standing wins") if _def.team != "" else tr("Last one standing wins")
		"together":
			return tr_n("Get %d point together", "Get %d points together", points) % points
	return tr("Most points wins")


# --- the result ------------------------------------------------------------------

func _result() -> Dictionary:
	var winner := _winner()
	var me: int = logic.presence.your_id
	var mine: bool = _side() != 0 and (winner == EVERYONE or winner == (_team() if _def.team != "" else me))
	var out := {title = tr("A draw"), note = "", icon = &"trophy", colour = Ui.color(&"world_text"), won = mine, rows = []}
	if winner == EVERYONE:
		out.title = tr("Everyone wins")
	elif winner > 0 and _def.team != "":
		var t: Dictionary = _def.teams[mini(winner, _def.teams.size()) - 1]
		out.merge({title = tr("%s wins") % t.name, icon = TeamMark.icon(winner), colour = TeamMark.over_world(t.colour)}, true)
	elif winner > 0:
		out.title = tr("You win") if mine else tr("%s wins") % name_of.call(winner)
	elif _def.round.win == "together":
		out.title = tr("Not this time")
	out.rows = _rows()
	out.note = _result_note(mine)
	return out


## Under the title: that your team won, and what you scored for it.
func _result_note(mine: bool) -> String:
	if _def.round.win == "together":
		return tr("%s of %s points together") % [Text.number(float(logic.vars.get("game_total", 0))), Text.number(_def.round.target)]
	if _def.team == "" or _side() == 0:
		return ""
	var score := int(_me().get("game_score", 0))
	var scored := tr_n("You scored %d point", "You scored %d points", score) % score if score > 0 else ""
	if not mine:
		return scored
	return "%s · %s" % [tr("That's your team"), scored] if scored != "" else tr("That's your team")


## The standings: every team, or the first PLACES players and you. None where
## the last one in wins, or everyone plays together.
func _rows() -> Array:
	var out := []
	if _def.round.win not in ["most", "first"]:
		return out
	if _def.team != "":
		var scores: Array = logic.vars.get("game_scores", [])
		for i in _def.teams.size():
			var t: Dictionary = _def.teams[i]
			out.append({score = float(scores[i]) if i < scores.size() else 0.0, icon = TeamMark.icon(i + 1),
				colour = TeamMark.over_world(t.colour), name = t.name, mine = _team() == i + 1, order = i})
		out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return a.score > b.score or a.score == b.score and a.order < b.order)
	else:
		var me: int = logic.presence.your_id
		var ranking := _ranking()
		for i in ranking.size():
			var id: int = ranking[i][1]
			if i < PLACES or id == me:
				out.append({score = ranking[i][0], icon = &"", colour = ScrimChip.PLAIN,
					name = tr("You") if id == me else name_of.call(id), mine = id == me})
	for r: Dictionary in out:
		r.place = 1 + (out if _def.team != "" else _ranking()).filter(func(o: Variant) -> bool:
			return (o.score if o is Dictionary else o[0]) > r.score).size()
		r.value = Text.number(r.score)
	return out
