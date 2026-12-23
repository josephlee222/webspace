class_name CreatorGameSetup
extends VBoxContainer
## The game's Setup tab: teams with their names and colours, how long a round
## lasts and how many people it takes, who wins, lives, how rounds start,
## whether wins are kept, and counters of the creator's own. A team or a
## counter opens in place to be changed.

const WINS: Array[String] = ["most", "first", "last", "together"]
const WIN_TITLES := {"most": "Most points when the time is up", "first": "First to a score", "last": "Last one standing",
	"together": "Everyone together"}
const WIN_HINTS := {"most": "", "first": "", "last": "", "together": "All points count towards one score"}
const TEAM_COUNTS: Array[int] = [0, 2, 3, 4]
const ROUND_STEP_S := 15
const WAIT_STEP_S := 5
const SWATCH_DP := 24.0
const COUNTER_ICONS: Array[StringName] = [&"star", &"key-round", &"gem", &"coins", &"heart", &"flag", &"hammer", &"leaf"]

var model: CreatorModel
var fields: CreatorParamFields
var _open := ""  # "team0", "counter1": the one being changed
var _shown := ""


func _init(m: CreatorModel) -> void:
	name = "Setup"
	B.spacing(self, &"2xl")
	model = m
	fields = CreatorParamFields.new(m)


func show_state(m: CreatorModel) -> void:
	var now := _state(m)
	if now != _shown:
		_shown = now
		_build(m.tools.game)


func _state(m: CreatorModel) -> String:
	return _open + JSON.stringify(m.tools.game.pieces.game())


## Changes a setting that no other control here depends on: nothing is built
## again, so the button under the finger stays.
func _change(change: Callable) -> void:
	change.call()
	_shown = _state(model)


func _build(game: CreatorGame) -> void:
	CreatorGameInspector.empty(self)
	B.add(self, [_teams(game), _rounds(game), _winning(game), _lasting(game), _counters(game), _off(game)])


func _teams(game: CreatorGame) -> Control:
	var teams := game.pieces.teams()
	var labels: Array = TEAM_COUNTS.map(func(n: int) -> String: return str(n) if n > 0 else tr("None"))
	var count := SegmentedControl.make(labels, maxi(TEAM_COUNTS.find(teams.size()), 0))
	count.name = "TeamCount"
	count.selected.connect(func(i: int) -> void: game.set_team_count(TEAM_COUNTS[i]))
	var box := B.section(tr("Teams"), [count])
	if teams.is_empty():
		box.add_child(Text.wrapped(tr("Everyone plays for themselves."), &"small"))
	for i in teams.size():
		var id := "team%d" % i
		var swatch := ColourSwatch.make(Color.html(String(teams[i].colour)), SWATCH_DP, tr("Colour"))
		swatch.disabled = true  # shown here; the row is what opens
		var row := _opening_row(id, String(teams[i].name), "")
		row.set_leading(B.align(swatch, &"start", &"center"))
		box.add_child(row)
		if _open == id:
			box.add_child(_team_fields(game, i, row, swatch))
	return box


func _team_fields(game: CreatorGame, i: int, row: ListRow, swatch: ColourSwatch) -> Control:
	var t: Dictionary = game.pieces.teams()[i]
	var name_field := fields.field({type = "text", name = "name", title = "Name", max_length = Contract.MAX_TEAM_NAME}, t.name,
		func(v: Variant) -> void:
			row.title = v
			_change(game.set_team.bind(i, "name", String(v))))
	var colour := fields.field({type = "colour", name = "colour", title = "Colour"}, t.colour, func(v: Variant) -> void:
		swatch.colour = Color.html(String(v))
		_change(game.set_team.bind(i, "colour", String(v))))
	return B.inset(B.vbox(&"lg", [name_field, colour]), [&"none", &"md"])


func _rounds(game: CreatorGame) -> Control:
	var seconds := StepperRow.new(tr("Round lasts"), int(Contract.MIN_ROUND_SECONDS), int(Contract.MAX_ROUND_SECONDS),
		int(game.value("round.seconds")))
	seconds.stepper.by = ROUND_STEP_S
	seconds.stepper.format = clock
	seconds.value_changed.connect(func(v: int) -> void: _change(game.set_value.bind("round.seconds", v)))
	var players := StepperRow.new(tr("Players needed"), 1, Contract.MAX_GAME_PLAYERS, int(game.value("round.players")))
	players.value_changed.connect(func(v: int) -> void: _change(game.set_value.bind("round.players", v)))
	var alone := String(game.value("round.start")) == "auto"
	var wait := int(game.value("round.wait"))
	var auto := ToggleRow.new(tr("Start by itself"), alone,
		tr("Once enough people are here") if alone else tr("Rounds start when someone presses a button"))
	auto.name = "Auto"
	auto.toggled.connect(func(on: bool) -> void: game.set_value("round.start", "auto" if on else "button"))
	var countdown := StepperRow.new(tr("Countdown before a round"), 0, Contract.MAX_ROUND_WAIT, wait)
	countdown.stepper.by = WAIT_STEP_S
	countdown.stepper.format = clock
	countdown.value_changed.connect(func(v: int) -> void: _change(game.set_value.bind("round.wait", v)))
	return B.section(tr("Rounds"), [seconds, players, auto, countdown])


## "3:00".
static func clock(seconds: int) -> String:
	@warning_ignore("integer_division")
	return "%d:%02d" % [seconds / 60, seconds % 60]


func _winning(game: CreatorGame) -> Control:
	var by := String(game.value("win.by"))
	var list := RadioList.make(WINS.map(func(w: String) -> String: return tr(WIN_TITLES[w])), maxi(WINS.find(by), 0),
		WINS.map(func(w: String) -> String: return tr(WIN_HINTS[w]) if WIN_HINTS[w] != "" else ""))
	list.name = "Win"
	list.selected.connect(func(i: int) -> void: game.set_value("win.by", WINS[i]))
	var box := B.section(tr("Who wins"), [B.card(list)])
	if CreatorGame.needs_target(by):
		var target := StepperRow.new(tr("Score to reach"), 1, Contract.MAX_GAME_TARGET, int(game.value("win.target")))
		target.name = "Target"
		target.value_changed.connect(func(v: int) -> void: _change(game.set_value.bind("win.target", v)))
		box.add_child(target)
	return box


func _lasting(game: CreatorGame) -> Control:
	var last := String(game.value("win.by")) == "last"
	var lives := StepperRow.new(tr("Lives each"), 1 if last else 0, Contract.MAX_GAME_LIVES, game.pieces.lives(),
		"" if last else tr("0: nobody goes out"))
	lives.name = "Lives"
	lives.value_changed.connect(func(v: int) -> void: _change(game.set_value.bind("lives", v)))
	var keep := ToggleRow.new(tr("Keep wins between visits"), bool(game.value("keep_wins")),
		tr("Each player's wins and the last results are there next time"))
	keep.name = "Keep"
	keep.toggled.connect(func(on: bool) -> void: _change(game.set_value.bind("keep_wins", on)))
	return B.section(tr("Lives and wins"), [lives, keep])


func _counters(game: CreatorGame) -> Control:
	var box := B.section(tr("Counters"), [Text.wrapped(tr("Numbers of your own that rules can change, such as keys found."), &"small")])
	for i in game.counters().size():
		var c: Dictionary = game.counters()[i]
		var id := "counter%d" % i
		var each := tr("Every player has their own") if c.get("each", false) else tr("One for everybody")
		var row := _opening_row(id, String(c.get("title", c.name)), each)
		row.set_icon(StringName(c.get("icon", "star")))
		box.add_child(row)
		if _open == id:
			box.add_child(_counter_fields(game, i, row))
	var add := B.button(tr("Add a counter"), &"outline", func() -> void:
		_open = "counter%d" % game.counters().size()
		game.add_counter())
	add.name = "AddCounter"
	add.visible = game.counters().size() < Contract.MAX_GAME_COUNTERS
	box.add_child(B.icon(add, &"plus", 18))
	return box


func _counter_fields(game: CreatorGame, i: int, row: ListRow) -> Control:
	var c: Dictionary = game.counters()[i]
	var title := fields.field({type = "text", name = "title", title = "Name", max_length = Contract.MAX_HUD_LABEL},
		String(c.get("title", c.name)), func(v: Variant) -> void:
			row.title = v
			_change(game.set_counter.bind(i, "title", String(v))))
	var icons := B.wrap_row(&"xs")
	for n in COUNTER_ICONS:
		var b := IconButton.make(n, String(n).replace("-", " "), func() -> void: game.set_counter(i, "icon", String(n)))
		b.selected = String(n) == String(c.get("icon", "star"))
		icons.add_child(b)
	var each := ToggleRow.new(tr("Every player has their own"), bool(c.get("each", false)))
	each.toggled.connect(func(on: bool) -> void: game.set_counter(i, "each", on))
	var show := ToggleRow.new(tr("Show it on the screen"), bool(c.get("show", true)))
	show.toggled.connect(func(on: bool) -> void: _change(game.set_counter.bind(i, "show", on)))
	var start := StepperRow.new(tr("Starts each round at"), 0, Contract.MAX_GAME_TARGET, int(c.get("start", 0)))
	start.value_changed.connect(func(v: int) -> void: _change(game.set_counter.bind(i, "start", v)))
	var drop := B.button(tr("Remove this counter"), &"plain", func() -> void:
		_open = ""
		game.remove_counter(i), &"danger")
	return B.inset(B.vbox(&"lg", [title, FieldRow.make(tr("Icon"), "", icons, FieldRow.Place.BELOW), each, show, start, drop]),
		[&"none", &"md"])


func _off(game: CreatorGame) -> Control:
	var b := B.button(tr("Turn the game off"), &"plain", func() -> void:
		game.stop()
		Snackbar.say(tr("The game is off. Its pieces are still here."), tr("Undo"), model.tools.undo), &"danger")
	b.name = "TurnOff"
	return b


## A row that opens and closes the fields under it.
func _opening_row(id: String, title: String, subtitle: String) -> ListRow:
	var row := ListRow.make(title, subtitle)
	row.name = "Row_" + id
	B.data(row.title_label)
	row.trailing.add_child(IconImage.of(&"chevron-up" if _open == id else &"chevron-down", 18))
	row.pressed.connect(func() -> void:
		_open = "" if _open == id else id
		show_state(model))
	return row
