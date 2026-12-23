class_name CreatorGameInspector
extends VBoxContainer
## The Game tool's panel (docs/creating.md "Games"): with no game yet, the
## ready-made starts; with one, its name and two tabs, Setup
## (CreatorGameSetup) and Rules (CreatorGameRules). Docked on the right on
## desktop, in the sheet on a phone. A piece picked in the world shows its own
## inspector here instead (CreatorPieceInspector).
##
## The tabs' controls are built again only when the game changed from outside
## (undo, a piece put down) or a line came or went, so typing is never cut off.

signal rename_pressed
## A ready-made start was picked: the world shows what to put down next.
signal started

enum Tab { SETUP, RULES }

var model: CreatorModel
var starts: VBoxContainer
var game_box: VBoxContainer
var title_label: Label
var tabs: SegmentedControl
var setup: CreatorGameSetup
var rules: CreatorGameRules
var tab := Tab.SETUP


func _init(m: CreatorModel) -> void:
	name = "GameInspector"
	model = m
	starts = B.named(B.vbox(&"md"), "Starts") as VBoxContainer
	B.add(starts, [B.hbox(&"", [IconImage.of(&"gamepad-2", 28, &"accent"), B.expand(Text.wrapped(tr("Turn this space into a game"), &"title"))]),
		Text.wrapped(tr("Rounds with a clock, points and winners. Pick how it starts; you can change everything after."), &"small")])
	for s in CreatorGame.STARTS:
		var card := Card.new()
		card.name = "Start_" + String(s.id)
		card.accessibility_name = tr(s.title)
		var words := B.vbox(&"xxs", [Text.wrapped(tr(s.title), &"heading"), Text.wrapped(tr(s.summary), &"small")])
		var row := B.hbox(&"md", [B.align(IconImage.of(s.icon, 24, &"accent"), &"start", &"center"), B.expand(words)])
		card.add_child(B.inset(row, &"md"))
		card.pressed.connect(_start.bind(s.id))
		starts.add_child(card)
	title_label = B.data(Text.wrapped("", &"title")) as Label
	var rename := IconButton.make(&"pencil", tr("Rename the game"), func() -> void: rename_pressed.emit())
	rename.name = "Rename"
	var head := B.hbox(&"", [IconImage.of(&"gamepad-2", 28, &"accent"),
		B.expand(B.vbox(&"xxs", [Text.caption(tr("Game")), title_label])), rename])
	tabs = SegmentedControl.make([tr("Setup"), tr("Rules")], 0)
	tabs.selected.connect(func(i: int) -> void:
		tab = i as Tab
		show_state(model))
	setup = CreatorGameSetup.new(m)
	rules = CreatorGameRules.new(m)
	game_box = B.named(B.vbox(&"2xl", [head, tabs, setup, rules]), "Game") as VBoxContainer
	B.add(self, [starts, game_box])


func show_state(m: CreatorModel) -> void:
	var game := m.tools.game
	var on := game.is_on()
	starts.visible = not on
	game_box.visible = on
	if not on:
		return
	var title := String(game.value("title"))
	title_label.text = title if title != "" else m.project.title
	if tabs.index != tab:
		tabs.index = tab
	setup.visible = tab == Tab.SETUP
	rules.visible = tab == Tab.RULES
	if setup.visible:
		setup.show_state(m)
	else:
		rules.show_state(m)


## Opens Rules at rule `i` (-1: no rule in particular).
func open_rule(i: int) -> void:
	tab = Tab.RULES if i >= 0 else Tab.SETUP
	if i >= 0:
		rules.open(i)
	show_state(model)


func _start(id: StringName) -> void:
	tab = Tab.SETUP
	model.tools.game.start(id)
	started.emit()


## Takes every child out of `box` (built again right after).
static func empty(box: Control) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
