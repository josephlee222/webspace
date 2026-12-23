class_name CreatorGameRules
extends VBoxContainer
## The game's Rules tab: each rule as sentences on pills, When (what starts
## it), If (what must hold) and Then (what happens). Tapping one opens it in
## place with a menu and settings for every line (CreatorStepsEditor); one is
## open at a time. A rule wsd would refuse says why on its card.

const WORD_DP := 44.0
## One line of a card: the word, the sentence and a pill share its middle.
const LINE_DP := 30.0
const WHEN := CreatorLines.Part.WHEN
const IF := CreatorLines.Part.IF
const THEN := CreatorLines.Part.THEN

var model: CreatorModel
var fields: CreatorParamFields
var _open := -1
var _shown := ""
var _rebuild_wanted := false


func _init(m: CreatorModel) -> void:
	name = "Rules"
	B.spacing(self, &"sm")
	model = m
	fields = CreatorParamFields.new(m)
	fields.rebuild = func() -> void: _rebuild_wanted = true


## Opens rule `i` for editing (-1: closes the open one).
func open(i: int) -> void:
	_open = i
	_rebuild_wanted = true


func show_state(m: CreatorModel) -> void:
	var now := _state(m)
	if now == _shown and not _rebuild_wanted:
		return
	_shown = now
	_rebuild_wanted = false
	CreatorGameInspector.empty(self)
	var game := m.tools.game
	var n := game.rules().size()
	if n == 0:
		add_child(Text.wrapped(tr("No rules yet. A rule says when something happens, and what happens then."), &"small"))
	for i in n:
		add_child(_editing(game, i) if i == _open else _card(game, i))
	var add := B.button(tr("Add a rule"), &"outline")
	add.name = "AddRule"
	B.icon(add, &"plus", 18)
	add.disabled = n >= Contract.MAX_GAME_RULES
	add.pressed.connect(func() -> void:
		var menu := Menu.make(_whens(game, ""), tr("When"))
		menu.picked.connect(func(id: StringName) -> void:
			open(n)
			game.add_rule(String(id)))
		menu.open_at(add))
	add_child(add)
	add_child(Text.wrapped(tr("%d of %d rules. Rules run on the server, so nobody can cheat by changing their app.")
		% [n, Contract.MAX_GAME_RULES], &"caption"))


## What the cards show: the game, and the pieces its lines name.
func _state(m: CreatorModel) -> String:
	var names: Array = m.tools.pieces.items().map(func(it: Dictionary) -> String: return m.tools.pieces.label(it.name))
	return JSON.stringify([m.tools.pieces.game(), names])


## A rule as sentences.
func _card(game: CreatorGame, i: int) -> Control:
	var r: Dictionary = game.rules()[i]
	var roles := game.roles(r)
	var when := game.lines.text(WHEN, r.get("when"), {})
	var icon := StringName(game.lines.def_of(WHEN, r.get("when")).get("icon", "zap"))
	var said := B.hbox(&"xs", [B.align(IconImage.of(icon, 18), &"start", &"center"), B.expand(B.data(Text.wrapped(when)))])
	B.height(said, LINE_DP)
	var box := B.vbox(&"sm", [_row(tr("When"), said)])
	var found := game.roles(r, true)
	for part: CreatorLines.Part in [IF, THEN]:
		var lines: Array = r.get("if" if part == IF else "then", [])
		if lines.is_empty():
			continue
		var pills := B.vbox(&"xs")
		for line: Variant in lines:
			pills.add_child(B.data(TonePill.make(game.lines.text(part, line, found if part == THEN else roles.merged(found, true)),
				&"warn" if part == IF else &"good")))
		box.add_child(_row(tr("If") if part == IF else tr("Then"), pills))
	var why := CreatorGameCheck.rule_problem(game, i)
	if why != "":
		var note := B.hbox(&"xs", [B.align(IconImage.of(&"triangle-alert", 18, &"danger"), &"start", &"center"),
			B.expand(Text.wrapped(why, &"small", &"danger"))])
		note.name = "Problem"
		box.add_child(note)
	var card := Card.new()
	card.name = "Rule%d" % i
	card.add_child(B.inset(box, &"md"))
	card.accessibility_name = tr("Rule %d: %s") % [i + 1, when]
	card.pressed.connect(func() -> void:
		open(i)
		show_state(model))
	return card


## The part's word, then what it says.
static func _row(word: String, what: Control) -> Control:
	var l := Text.make(word, &"small")
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	B.size(l, WORD_DP, LINE_DP)
	return B.hbox(&"sm", [B.align(l, &"start", &"start"), B.expand(what)])


## The open rule: its When, If and Then lines with their settings.
func _editing(game: CreatorGame, i: int) -> Control:
	var r: Dictionary = (game.rules()[i] as Dictionary).duplicate(true)
	var ifs: Array = r.get_or_add("if", [])
	var then: Array = r.get_or_add("then", [])
	var save := func(built_again: bool, tag: String) -> void:
		game.set_rule(i, r, tag)
		_shown = _state(model)
		_rebuild_wanted = _rebuild_wanted or built_again
	var up := IconButton.make(&"arrow-up", tr("Earlier"), _move.bind(game, i, -1))
	up.disabled = i == 0
	var down := IconButton.make(&"arrow-down", tr("Later"), _move.bind(game, i, 1))
	down.disabled = i == game.rules().size() - 1
	var copy := IconButton.make(&"copy", tr("Copy this rule"), func() -> void:
		open(i + 1)
		game.copy_rule(i))
	copy.disabled = game.rules().size() >= Contract.MAX_GAME_RULES
	var drop := IconButton.make(&"trash-2", tr("Remove this rule"), func() -> void:
		open(-1)
		game.remove_rule(i))
	drop.set_look(&"plain", &"danger")
	var head := B.wrap_row(&"none", [B.expand(Text.heading(tr("Rule %d") % (i + 1))), B.hbox(&"none", [up, down, copy, drop])])
	var done := B.button(tr("Done"), &"tonal", func() -> void:
		open(-1)
		show_state(model), &"accent")
	done.name = "Done"
	var box := B.vbox(&"sm", [head, _when(game, r, save),
		fields.steps.part(IF, ifs, game.roles(r), Contract.MAX_PIECE_IFS, save),
		fields.steps.part(THEN, then, game.roles(r, true), Contract.MAX_PIECE_STEPS, save), done])
	box.name = "Rule%d" % i
	return B.named(B.vbox(&"md", [HSeparator.new(), box, HSeparator.new()]), "Open")


func _when(game: CreatorGame, r: Dictionary, save: Callable) -> Control:
	var when: Dictionary = r.when
	var def := game.lines.def_of(WHEN, when)
	var kind := CreatorStepsEditor.kind_button(tr(String(def.get("title", ""))),
		func() -> Array: return _whens(game, String(when.get("on", ""))), tr("When"), func(id: String) -> void:
			if id != when.get("on"):
				r["when"] = game.lines.new_line(WHEN, id, {})
				save.call(true, ""))
	var box := B.vbox(&"sm", [Text.make(tr("When"), &"small"), kind])
	for f: Dictionary in def.get("fields", []):
		var key := String(f.name)
		box.add_child(fields.field(f, when.get(key, f.get("default")), func(v: Variant) -> void:
			when[key] = v
			save.call(false, "when." + key)))
	var card := B.card(B.inset(box, &"md"), &"Card")
	card.name = "When"
	return card


func _whens(game: CreatorGame, current: String) -> Array:
	return game.lines.offered(WHEN, {}).map(func(kind: String) -> Dictionary:
		var def: Dictionary = game.lines.lib.whens[kind]
		return {id = StringName(kind), text = tr(String(def.title)), icon = StringName(def.get("icon", "zap")),
			checked = kind == current})


func _move(game: CreatorGame, i: int, by: int) -> void:
	open(i + by)
	game.move_rule(i, by)
