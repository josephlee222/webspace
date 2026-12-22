extends GutTest
## v0.2 M11-A: 2D panes. Markdown is escaped (a space can't send BBCode),
## answer buttons never rest on colour, documents fill in from the room's
## values within the text budget, the view draws every block kind and
## sends presses, only the nearest panes on screen render, and two visitors
## on a real wsd see a pane button press and a personal pane.

const WsdProcess := preload("res://tests/helpers/wsd_process.gd")
const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")

const DOC := {
	"format": "webspace-pane/1", "size": [4, 2.25], "title": "Round {{vars.round}}",
	"blocks": [
		{"heading": "Question {{vars.round}} of 5"},
		{"text": "**{{data.question}}** by {{me.name}}"},
		{"countdown": "question", "seconds": 20},
		{"choices": "data.options", "name": "answer", "columns": 2, "selected": "me.answer", "correct": "data.correct"},
		{"row": [{"button": "Start", "name": "start", "value": "go"}, {"progress": "data.done", "of": "data.total"}]},
		{"table": "data.top", "columns": ["name", "score"]},
		{"image": "pics/a.png"},
		{"slides": ["pics/a.png", "pics/b.png"], "seconds": 4},
		{"spacer": 8},
	],
}

const LOGIC := {
	"format": "webspace-logic/1",
	"panes": {"board": {"document": "panes/board.json", "focus": 3, "visible": true}, "mine": {"document": "panes/mine.json"}},
}

const TOASTS := {
	"format": "webspace-pane/1", "title": "Toast lab",
	"blocks": [
		{"text": "The room sends each visitor 2 toasts a second."},
		{"row": [
			{"button": "Toast me", "name": "me"},
			{"button": "Toast everyone", "name": "all", "style": "plain"},
			{"button": "Chat line", "name": "chat", "style": "plain"},
			{"button": "Portal card", "name": "portal", "style": "plain"},
		], "gap": "sm"},
	],
}


## A stand-in for SpaceLogic: the values a document binds to.
class Source:
	extends RefCounted
	var vars := {}
	var machines := {}
	var timers := {}
	var me := {}
	var state := {visible = true, data = {}, personal = false}
	var presses: Array = []
	var can_press := true

	func pane_state(_name: String) -> Dictionary:
		return state

	func my_vars() -> Dictionary:
		return me

	func press_pane(pane: String, button: String, value: String) -> bool:
		presses.append([pane, button, value])
		return can_press

	func status_note() -> String:
		return "" if can_press else "Interactive parts need a connection"


var _store := ""


func before_each() -> void:
	_store = OS.get_cache_dir().path_join("webspace-gut-panes-%d" % Time.get_ticks_usec())


func after_each() -> void:
	Snackbar.clear_all()
	WsdProcess._remove_dir(_store)


func test_markdown_is_escaped_and_paired() -> void:
	var cases := {
		"plain": "plain",
		"**bold** and *it*": "[b]bold[/b] and [i]it[/i]",
		"_it_ snake_case_name": "[i]it[/i] snake_case_name",
		"`a [b]`": "[code]a [lb]b][/code]",
		"[url=https://x]tap[/url]": "[lb]url=https://x]tap[lb]/url]",
		"[img]http://x/a.png[/img]": "[lb]img]http://x/a.png[lb]/img]",
		"**open": "**open",
		"*a **b** c*": "[i]a [b]b[/b] c[/i]",
		"**a *b** c*": "[b]a [i]b*[/i] c*[/b]",
		"- one\n- two": " •  one\n •  two",
		"1. first": " 1.  first",
		"# Title": "[b]Title[/b]",
		"\\*not\\* \\[x]": "*not* [lb]x]",
	}
	for md: String in cases:
		assert_eq(MarkdownText.to_bbcode(md), cases[md], md)
	# Hostile: deep nesting, long input, stray brackets; tags always balance.
	var hostile := ["*".repeat(500), "[".repeat(300), "**_`*".repeat(200), "a\n".repeat(5000), "[/b][/i][/code]"]
	for md: String in hostile:
		var bb := MarkdownText.to_bbcode(md)
		assert_eq(bb.count("[b]"), bb.count("[/b]"), "bold pairs: %s" % md.left(20))
		assert_eq(bb.count("[i]"), bb.count("[/i]"), "italics pair: %s" % md.left(20))
		assert_eq(bb.count("[code]"), bb.count("[/code]"), "code pairs: %s" % md.left(20))
		assert_false(bb.contains("[/b][/i][/code]"), "a space's own tags never survive")
		assert_lte(bb.length(), MarkdownText.MAX_CHARS * 6, "bounded")
	var name := "*Ada_*[x]"
	assert_eq(MarkdownText.to_bbcode(MarkdownText.escape_markdown(name)), "*Ada_*[lb]x]", "escaped values show as written")


func test_markdown_text_shows_it() -> void:
	var t := MarkdownText.make("**Hi** [there]")
	add_child_autofree(t)
	assert_eq(t.get_parsed_text(), "Hi [there]")
	assert_eq(t.auto_translate_mode, Node.AUTO_TRANSLATE_MODE_DISABLED, "a space's words are data")


func test_choice_colours_are_readable_and_never_alone() -> void:
	for scheme in UiTokens.Scheme.values():
		var p := UiTokens.palette(scheme)
		for tone: StringName in ChoiceButton.TONES:
			assert_gte(UiTokens.contrast(p[&"on_choice"], p[tone]), 4.5, "letter on %s, scheme %d" % [tone, scheme])
			for bg: StringName in [&"bg", &"surface", &"sheet"]:
				assert_gte(UiTokens.contrast(p[tone], p[bg]), 3.0, "%s on %s, scheme %d" % [tone, bg, scheme])
	var shapes := {}
	for i in ChoiceButton.COUNT:
		var b := ChoiceButton.make(i, "Paris")
		add_child_autofree(b)
		shapes[ChoiceButton.shape_of(i)] = true
		assert_eq(b.accessibility_name, "%s: Paris" % ChoiceButton.LETTERS[i])
	assert_eq(shapes.size(), ChoiceButton.COUNT, "a shape each")
	var b := ChoiceButton.make(1, "Rome")
	add_child_autofree(b)
	watch_signals(b)
	b.pressed.emit()
	assert_signal_emitted_with_parameters(b, "chosen", [1])
	b.state = ChoiceButton.State.WRONG
	assert_true(b.state_icon.visible, "wrong shows a cross, not only red")
	assert_string_contains(b.accessibility_name, "wrong")
	b.state = ChoiceButton.State.DIMMED
	assert_lt(b.modulate.a, 1.0)
	b.pressed.emit()
	assert_signal_emit_count(b, "chosen", 1, "a dimmed answer can't be picked")


func test_ws_pane_nodes_read_safely() -> void:
	assert_eq(WsPaneExtension.read("board", [4, 2.25]), {name = "board", size = Vector2(4, 2.25)})
	assert_eq(WsPaneExtension.read("board", [400, 0.01]).size, Vector2(16, 0.25), "clamped")
	assert_eq(WsPaneExtension.read("board", "big").size, WsPaneExtension.DEFAULT_SIZE)
	assert_eq(WsPaneExtension.read("bad name", [1, 1]), {})
	assert_eq(WsPaneExtension.read(3, [1, 1]), {})


func test_logic_file_pane_start_and_focus() -> void:
	var d := LogicDef.parse(JSON.stringify(LOGIC))
	assert_eq(d.panes.board, {document = "panes/board.json", focus = 3.0, visible = true, style = "", npc = ""})
	assert_false(d.panes.mine.visible, "panes start hidden")
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	logic.use(d)
	assert_true(logic.pane_state("board").visible, "offline: as logic.json starts it")
	assert_false(logic.pane_state("mine").visible)
	assert_false(logic.press_pane("board", "start"), "no room: nothing to press")


func test_room_states_split_public_and_personal() -> void:
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	watch_signals(logic)
	logic.handle({type = "logic", full = true, panes = {board = {visible = false, data = {}}},
		personal = {mine = {visible = true, data = {q = "Yours"}}}})
	assert_signal_emitted(logic, "panes_changed")
	assert_false(logic.pane_state("board").visible, "the room hid it")
	assert_eq(logic.pane_state("mine"), {visible = true, data = {q = "Yours"}, personal = true})
	assert_eq(logic.personal_panes(), PackedStringArray(["mine"]))
	logic.handle({type = "logic", personal = {mine = {visible = false}}})
	assert_eq(logic.personal_panes(), PackedStringArray())


## Records document fetches instead of downloading.
class FetchSpy:
	extends SpacePanes
	var fetched := PackedStringArray()

	func _fetch_document(pane: String) -> void:
		_fetching[pane] = true
		fetched.append(pane)


func test_sheet_only_panes_fetch_once_they_show() -> void:
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	var panes := FetchSpy.new()
	add_child_autofree(panes)
	panes.follow(logic)
	panes.add(autofree(Node3D.new()))  # no pane nodes at all
	assert_eq(panes.fetched, PackedStringArray(["board"]), "shown at the start: fetched; a hidden one waits")
	logic.handle({type = "logic", full = true, panes = {board = {visible = true, data = {}}}})
	assert_eq(panes.fetched, PackedStringArray(["board"]), "the room's start shows no personal sheet")
	# The quiz shows each player's answer sheet in an ordinary update, not
	# a full state: that is what left the sheet on "Loading…" (0.2 device check).
	logic.handle({type = "logic", personal = {mine = {visible = true, data = {}}}})
	assert_eq(panes.fetched, PackedStringArray(["board", "mine"]), "a personal sheet shows: fetched")
	logic.handle({type = "logic", personal = {mine = {visible = true, data = {q = "2"}}}})
	assert_eq(panes.fetched, PackedStringArray(["board", "mine"]), "once each")


func test_document_fills_from_the_room() -> void:
	var r := SpacePanes.parse_document(JSON.stringify(DOC).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	assert_eq(r.document.texture, Vector2i(1024, 576))
	var src := Source.new()
	src.vars = {round = 2.0}
	src.me = {name = "*Ada*", answer = "Rome"}
	src.state.data = {question = "Capital of Italy?", options = ["Paris", "Rome", {"text": "Oslo", "value": "o"}],
		correct = "", done = 3, total = 4, top = [{"name": "Ada", "score": 3}, ["Bo", 1]]}
	src.timers = {question = {running = true, end_ms = 10_500}}
	var m := PaneModel.make("board", src)
	m.clock = func() -> int: return 1_000
	m.set_document(r.document)
	m.begin()
	var blocks := m.blocks()
	assert_eq(m.title(), "Round 2", "whole numbers without .0")
	assert_eq(m.fill(blocks[1].text, true), "**Capital of Italy?** by \\*Ada\\*", "values escaped in Markdown")
	var choices := m.choices(blocks[3])
	assert_eq(choices.map(func(c: Dictionary) -> String: return c.value), ["Paris", "Rome", "o"])
	assert_eq(choices[1].state, ChoiceButton.State.CHOSEN)
	assert_false(m.revealed(blocks[3]))
	src.state.data.correct = "Paris"
	choices = m.choices(blocks[3])
	assert_eq(choices.map(func(c: Dictionary) -> int: return c.state),
		[ChoiceButton.State.RIGHT, ChoiceButton.State.WRONG, ChoiceButton.State.DIMMED])
	assert_true(m.revealed(blocks[3]))
	assert_eq(m.countdown(blocks[2]), {left = 9.5, fraction = 9.5 / 20.0, running = true})
	assert_eq(PaneModel.countdown_text(9.5), "10")
	assert_eq(PaneModel.countdown_text(65), "1:05")
	assert_almost_eq(m.progress(blocks[4].children[1]), 0.75, 0.001)
	assert_eq(m.rows(blocks[5]), [["Ada", "3"], ["Bo", "1"]])
	assert_eq(m.slide(blocks[7]), "pics/a.png")
	m.clock = func() -> int: return 5_000
	assert_eq(m.slide(blocks[7]), "pics/b.png", "slides follow the room's clock")
	# The budget: filled text over 4 KB is cut.
	src.state.data.question = "x".repeat(5000)
	m.begin()
	var long := m.fill(blocks[1].text)
	assert_lte(long.to_utf8_buffer().size(), Contract.MAX_PANE_TEXT)
	assert_true(long.ends_with(PaneModel.ELLIPSIS))
	assert_eq(m.fill("{{data.question}}"), "", "nothing left after the budget")


func test_view_draws_blocks_and_sends_presses() -> void:
	var r := SpacePanes.parse_document(JSON.stringify(DOC).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	var src := Source.new()
	src.state.data = {question = "Q", options = ["A1", "A2"]}
	var m := PaneModel.make("board", src)
	m.set_document(r.document)
	var wall := PaneDocumentView.make(m)
	add_child_autofree(wall)
	var view := PaneDocumentView.make(m, true)
	add_child_autofree(view)
	watch_signals(view)
	var grid := view.find_child("Choices", true, false) as GridContainer
	assert_eq(grid.get_child_count(), 2)
	assert_eq((grid.get_child(0) as ChoiceButton).label.text, "A1")
	assert_true(view.ticks(), "countdown and slides tick")
	src.state.data.options = ["A1", "A2", "A3", "A4"]
	m.refresh()
	m.flush()
	assert_eq(grid.get_child_count(), 4, "rebuilt for a new count")
	var first := grid.get_child(0)
	src.state.data.options = ["B1", "B2", "B3", "B4"]
	m.refresh()
	m.flush()
	assert_same(grid.get_child(0), first, "same count: no node churn")
	(grid.get_child(2) as ChoiceButton).chosen.emit(2)
	assert_eq(src.presses, [["board", "answer", "B3"]])
	assert_eq((grid.get_child(2) as ChoiceButton).state, ChoiceButton.State.CHOSEN, "shown at once")
	var key := InputEventKey.new()
	key.keycode = KEY_4
	key.pressed = true
	view._unhandled_key_input(key)
	assert_eq(src.presses.back(), ["board", "answer", "B4"], "4 picks D")
	var start := view.find_children("", "Button", true, false).filter(
		func(b: Node) -> bool: return b is Button and (b as Button).text == "Start")
	assert_eq(start.size(), 1)
	src.can_press = false
	(start[0] as Button).pressed.emit()
	assert_eq(src.presses.back(), ["board", "start", "go"])
	assert_signal_emitted_with_parameters(view, "note_requested", ["Interactive parts need a connection"])
	var wall_grid := wall.find_child("Choices", true, false) as GridContainer
	assert_false((wall_grid.get_child(0) as ChoiceButton).clickable, "the wall takes no input")


## v0.3 M13.22-M13.24: layout fields and the divider, badge and icon blocks.
const LAYOUT_DOC := {
	"format": "webspace-pane/1", "size": [4, 2.25], "gap": "md",
	"blocks": [
		{"heading": "Centred", "align": "center"},
		{"row": [{"text": "Wide", "width": 0.75}, {"button": "Go", "name": "go", "align": "end"}], "gap": "xl", "valign": "center"},
		{"text": "Boxed", "style": "card", "pad": ["sm", "lg"]},
		{"divider": ""},
		{"divider": "{{vars.label}}"},
		{"badge": "{{vars.count}} left", "style": "warning"},
		{"icon": "trophy", "size": 40, "align": "center"},
		{"icon": "no-such-icon"},
		{"button": "Half", "name": "half", "width": 0.5, "align": "end"},
	],
}


func test_layout_fields_are_drawn() -> void:
	var r := SpacePanes.parse_document(JSON.stringify(LAYOUT_DOC).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	assert_eq(r.problems, PackedStringArray())
	var src := Source.new()
	src.vars = {label = "Scores", count = 3}
	var m := PaneModel.make("board", src)
	m.set_document(r.document)
	var view := PaneDocumentView.make(m)
	add_child_autofree(view)
	var blocks := view.content.get_children()
	assert_eq(view.content.theme_type_variation, &"VBoxMd", "document gap md")
	assert_eq((blocks[0] as Label).horizontal_alignment, HORIZONTAL_ALIGNMENT_CENTER, "text lines up, the block still fills")
	var row := blocks[1] as WrapRow
	assert_eq(row.theme_type_variation, &"HBoxXl", "row gap xl")
	assert_almost_eq(row.get_child(0).size_flags_stretch_ratio, 0.75, 0.001)
	assert_almost_eq(row.get_child(1).size_flags_stretch_ratio, 0.25, 0.001, "the rest of the row")
	assert_eq(row.get_child(1).size_flags_horizontal, Control.SIZE_EXPAND | Control.SIZE_SHRINK_END)
	assert_eq(row.get_child(0).size_flags_vertical, Control.SIZE_SHRINK_CENTER, "valign")
	assert_eq(row.get_child_count(), 2, "the widths add up to 1: no room left over")
	var card := blocks[2] as PanelContainer
	assert_eq(card.theme_type_variation, &"SurfaceNeutral")
	assert_eq((card.get_child(0) as Inset).dp, Vector4(8, 16, 8, 16), "pad inside the surface")
	assert_true(blocks[3] is HSeparator)
	var labelled := blocks[4]
	assert_string_starts_with(String(labelled.name), "TitledDivider")
	assert_eq((labelled.find_children("", "Label", true, false)[0] as Label).text, "Scores")
	var chip := blocks[5] as StatusChip
	assert_eq(chip.text, "3 left")
	assert_eq(chip.tone, &"warn", "a badge's style is its colour")
	var icon := blocks[6] as IconImage
	assert_eq(icon.size_flags_horizontal, Control.SIZE_SHRINK_CENTER)
	assert_true(icon.visible and icon.texture != null)
	assert_false((blocks[7] as IconImage).visible, "an unknown icon shows nothing")
	var line := blocks[8] as HBoxContainer
	assert_eq(line.get_child_count(), 3)
	assert_false(line.get_child(2).visible, "aligned to the end: no room after it")
	assert_almost_eq(line.get_child(1).size_flags_stretch_ratio, 0.5, 0.001)
	src.vars.label = "Final"
	m.refresh()
	m.flush()
	assert_eq((labelled.find_children("", "Label", true, false)[0] as Label).text, "Final", "bindings refresh")


const GAME_DOC := {
	"format": "webspace-pane/1",
	"blocks": [
		{"text": "No plots yet", "if": "!me.plots"},
		{"each": "me.plots", "as": "plot", "blocks": [
			{"row": [{"text": "{{plot.crop}}"}, {"button": "Harvest", "name": "harvest", "value": "{{plot.at}}",
				"enabled": "plot.ready"}]},
			{"badge": "Ready", "if": "plot.ready"},
		]},
		{"choices": "data.seeds", "name": "seed", "enabled": "!me.busy"},
	],
}


func test_each_if_and_enabled() -> void:
	var r := SpacePanes.parse_document(JSON.stringify(GAME_DOC).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	assert_eq(r.problems, PackedStringArray())
	var src := Source.new()
	src.state.data = {seeds = ["Carrot", "Tomato"]}
	var m := PaneModel.make("plot", src)
	m.set_document(r.document)
	var view := PaneDocumentView.make(m, true)
	add_child_autofree(view)
	var blocks := view.content.get_children()
	var each := blocks[1]
	assert_true(blocks[0].visible, "no plots: the note shows")
	assert_eq(each.get_child_count(), 0)
	src.me = {plots = [{crop = "Carrot", at = 3, ready = true}, {crop = "Tomato", at = 7, ready = false}]}
	m.refresh()
	m.flush()
	assert_false(blocks[0].visible, "plots: the note hides")
	assert_eq(each.get_child_count(), 4, "a row and a badge for each plot")
	var texts := each.find_children("", "RichTextLabel", true, false).map(func(t: RichTextLabel) -> String:
		return t.get_parsed_text().strip_edges())
	assert_eq(texts, ["Carrot", "Tomato"], "item bindings fill per item")
	var buttons: Array = each.find_children("", "Button", true, false).filter(func(b: Button) -> bool:
		return b.text == "Harvest")
	assert_eq(buttons.size(), 2)
	assert_false(buttons[0].disabled, "ready")
	assert_true(buttons[1].disabled, "not ready: greyed")
	assert_true(each.get_child(1).visible, "the ready plot's badge")
	assert_false(each.get_child(3).visible, "no badge on the growing one")
	buttons[0].pressed.emit()
	assert_eq(src.presses, [["plot", "harvest", "3"]], "the item's value goes to the room")
	var grid := view.open_choices() as GridContainer
	assert_not_null(grid)
	src.me.busy = true
	m.refresh()
	m.flush()
	assert_false((grid.get_child(0) as ChoiceButton).clickable, "enabled false: no picking")
	assert_null(view.open_choices())
	# The list shrinks: rebuilt; values change: filled in place.
	src.me.plots = [{crop = "Pumpkin", at = 1, ready = true}]
	m.refresh()
	m.flush()
	assert_eq(each.get_child_count(), 2)


const STEPPER_DOC := {
	"format": "webspace-pane/1",
	"blocks": [
		{"row": [{"stepper": "carrot", "min": 1, "max": 4, "default": 2},
			{"button": "Buy {{input.carrot}}", "name": "buy_carrot", "value": "{{input.carrot}}"}]},
	],
}


func test_stepper_clamps_and_the_button_sends_its_number() -> void:
	var r := SpacePanes.parse_document(JSON.stringify(STEPPER_DOC).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	assert_eq(r.problems, PackedStringArray())
	var src := Source.new()
	var m := PaneModel.make("shop", src)
	m.set_document(r.document)
	var view := PaneDocumentView.make(m, true)
	add_child_autofree(view)
	var s := view.find_children("", "Stepper", true, false)[0] as Stepper
	var buy := view.find_children("", "Button", true, false).filter(func(b: Button) -> bool:
		return b.text.begins_with("Buy"))[0] as Button
	assert_eq(s.value, 2, "starts at its default")
	assert_eq(buy.text, "Buy 2")
	s.plus.pressed.emit()
	m.flush()
	assert_eq(buy.text, "Buy 3", "the button's label follows the stepper")
	buy.pressed.emit()
	assert_eq(src.presses, [["shop", "buy_carrot", "3"]], "the number goes to the room")
	s.plus.pressed.emit()
	s.plus.pressed.emit()
	assert_eq(s.value, 4, "never past max")
	assert_true(s.plus.disabled, "+ greys out at max")
	for i in 5:
		s.minus.pressed.emit()
	assert_eq(s.value, 1, "never under min")
	assert_true(s.minus.disabled)
	# A refresh from the room keeps the visitor's number; hiding starts again.
	m.refresh()
	m.flush()
	assert_eq(s.value, 1)
	src.state = {visible = false, data = {}, personal = false}
	m.refresh()
	src.state = {visible = true, data = {}, personal = false}
	m.refresh()
	m.flush()
	assert_eq(s.value, 2, "shown again: back to the default")


func test_conditions_and_items() -> void:
	var src := Source.new()
	src.vars = {n = 0, word = "", on = true, list = [], dict = {a = 1}}
	var m := PaneModel.make("p", src)
	assert_true(m.truthy(""), "no condition")
	assert_false(m.truthy("vars.n"))
	assert_true(m.truthy("!vars.n"))
	assert_false(m.truthy("vars.word"))
	assert_true(m.truthy("vars.on"))
	assert_false(m.truthy("vars.list"))
	assert_false(m.truthy("vars.missing"))
	assert_true(m.truthy("!vars.missing"))
	src.vars.many = range(40)
	assert_eq(m.each_items({text = "vars.many"}).size(), Contract.MAX_PANE_EACH)
	assert_eq(m.each_items({text = "vars.dict"}), [1], "an object's values")
	assert_eq(m.each_items({text = "vars.n"}), [], "not a list")
	m.enter("item", {crop = "Carrot"})
	m.enter("seed", "Tomato")
	assert_eq(m.fill("{{item.crop}} {{seed}} {{item}}"), "Carrot Tomato {\"crop\":\"Carrot\"}")
	m.leave()
	m.leave()
	assert_eq(m.fill("{{item.crop}}"), PaneModel.MISSING, "outside the each")


func test_row_widths_are_shares_of_the_row() -> void:
	var lone := [{"kind": "button", "width": 0.4}, {"kind": "badge"}]
	assert_almost_eq(PaneLayout.leftover_share(lone), 0.6, 0.001, "a lone 40 % button leaves 60 % empty")
	assert_eq(PaneLayout.leftover_share([{"kind": "button", "width": 0.4}, {"kind": "text"}]), 0.0, "text takes the rest")
	assert_almost_eq(PaneLayout.rest_share([{"kind": "button", "width": 0.4}, {"kind": "text"}]), 0.6, 0.001)
	assert_eq(PaneLayout.rest_share([{"kind": "text"}, {"kind": "text"}]), 1.0, "no widths: equal shares")
	assert_eq(PaneLayout.leftover_share([{"kind": "icon"}]), 0.0)
	for what: String in PaneLayout.SPACE_ICONS:
		assert_true(IconImage.known(PaneLayout.SPACE_ICONS[what]), "%s icon is bundled" % what)


func test_pane_steps_are_kit_steps() -> void:
	for step: StringName in UiTokens.PANE_STEPS:
		assert_true(UiTokens.STEPS.has(UiTokens.PANE_STEPS[step]), "%s is a kit step" % step)
	assert_eq(PaneLayout.step("xxl"), &"2xl")
	assert_eq(PaneLayout.step(""), PaneLayout.DEFAULT_GAP)


func test_pane_update_is_cheap() -> void:
	var r := SpacePanes.parse_document(JSON.stringify(DOC).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	var src := Source.new()
	src.state.data = {question = "Q", options = ["A1", "A2", "A3", "A4"], top = []}
	var m := PaneModel.make("board", src)
	m.set_document(r.document)
	var view := PaneDocumentView.make(m)
	add_child_autofree(view)
	var times: Array[int] = []
	for i in 21:
		src.state.data.question = "Question %d" % i
		src.state.data.top = [{"name": "Ada", "score": i}]
		var t := Time.get_ticks_usec()
		m.refresh()
		m.flush()
		times.append(Time.get_ticks_usec() - t)
	times.sort()
	gut.p("pane update: median %d us, worst %d us" % [times[10], times.back()])
	assert_lt(times[10], 4000, "a pane update stays under 4 ms on the main thread")


func test_only_the_nearest_panes_render() -> void:
	var cam := Camera3D.new()
	add_child_autofree(cam)
	cam.current = true
	var panes := SpacePanes.new()
	add_child_autofree(panes)
	panes.camera = func() -> Camera3D: return cam
	var room := Node3D.new()
	add_child_autofree(room)
	for i in 7:
		var s := PaneSurface.create("p%d" % i, Vector2(1, 1), Vector2i(64, 64))
		s.position = Vector3((i - 3) * 1.2, 0, -3.0 - i)
		room.add_child(s)
		panes.surfaces.append(s)
	var far := PaneSurface.create("far", Vector2(1, 1), Vector2i(64, 64))
	far.position = Vector3(0, 0, -40)
	room.add_child(far)
	panes.surfaces.append(far)
	await wait_process_frames(3)
	panes.update_live()
	var live := panes.surfaces.filter(func(s: PaneSurface) -> bool: return s.live)
	assert_eq(live.size(), SpacePanes.MAX_LIVE)
	assert_false(far.live, "beyond 30 m: frozen")
	var frozen: PaneSurface = panes.surfaces[6]
	assert_false(frozen.live)
	var before := frozen.renders
	frozen.request_update()
	await wait_process_frames(3)
	assert_eq(frozen.renders, before, "a frozen pane waits")
	frozen.set_live(true)
	await wait_process_frames(3)
	assert_gt(frozen.renders, before, "and catches up when live")
	# Hits: the front of a pane, not its back or beside it.
	var s0: PaneSurface = panes.surfaces[3]
	assert_eq(s0.hit(Vector3(s0.position.x, 0, 0), Vector3(0, 0, -1)), Vector2.ZERO)
	assert_null(s0.hit(Vector3(s0.position.x, 0, -20), Vector3(0, 0, 1)), "from behind")
	assert_null(s0.hit(Vector3(s0.position.x + 2, 0, 0), Vector3(0, 0, -1)), "beside")
	assert_same(panes.hit(Vector3(s0.position.x, 0, 0), Vector3(0, 0, -1)), s0)


## Two walls show one pane (the quiz's scores): both repaint, show and hide
## with it, and the one that drew first is not the only one that follows.
func test_every_surface_of_a_pane_follows_it() -> void:
	var src := Source.new()
	src.state = {visible = true, data = {}, personal = false}
	var m := PaneModel.make("scores", src)
	var room := Node3D.new()
	add_child_autofree(room)
	var walls: Array[PaneSurface] = []
	for i in 2:
		var s := PaneSurface.create("scores", Vector2(1, 1), Vector2i(64, 64))
		room.add_child(s)
		s.follow(m.changed, m.is_visible)
		walls.append(s)
	await wait_process_frames(4)
	var before := [walls[0].renders, walls[1].renders]
	src.state = {visible = true, data = {rows = [{name = "Ada"}]}, personal = false}
	m.refresh()
	await wait_process_frames(4)
	for i in 2:
		assert_gt(walls[i].renders, before[i], "wall %d repaints with new rows" % i)
	src.state = {visible = false, data = {}, personal = false}
	m.refresh()
	m.flush()
	assert_false(walls[0].visible or walls[1].visible, "both hide")
	walls[1].free()
	src.state = {visible = true, data = {}, personal = false}
	m.refresh()
	m.flush()
	assert_true(walls[0].visible, "a wall that is gone leaves the others following")


func test_document_size_scales_the_view() -> void:
	var s: PaneSurface = autofree(PaneSurface.create("stage", Vector2(8, 4.5), Vector2i(64, 64)))
	assert_eq(s.layout_size(), Vector2(1280, 720), "160 dp a metre of pane")
	s.set_design(Vector2i(1024, 576), 4.0)
	assert_eq(s.layout_size(), Vector2(640, 360), "a 4 m document on an 8 m pane shows twice as big")
	assert_eq(s.viewport.size, Vector2i(1024, 576))


func test_images_decode_within_limits() -> void:
	var img := Image.create_empty(1500, 300, false, Image.FORMAT_RGBA8)
	var small := SpacePanes.decode_image(img.save_png_to_buffer())
	assert_eq(small.get_size(), Vector2i(1024, 205), "shown at most 1024 px a side")
	var huge := Image.create_empty(2100, 8, false, Image.FORMAT_RGB8)
	assert_null(SpacePanes.decode_image(huge.save_png_to_buffer()), "over 2048 px: refused")
	assert_null(SpacePanes.decode_image("not a picture at all".to_utf8_buffer()))
	assert_not_null(SpacePanes.decode_image(img.save_jpg_to_buffer()))


## A pane button on a real wsd: the room shows a personal pane to the one
## who pressed, and the public pane's data to both.
func test_pane_button_on_a_real_room() -> void:
	var wsd := WsdProcess.new()
	var rules := {
		"format": "webspace-rules/1",
		"vars": {"presses": 0},
		"rules": [{"when": "pane.button", "pane": "board", "button": "start", "do": [
			{"set": "presses", "to": "presses + 1"},
			{"set_pane": "board", "data": {"who": "player.name"}},
			{"show_pane": "mine", "to": "player.id", "data": {"q": "'Just for you'"}},
		]}],
	}
	var logic_json := LOGIC.duplicate(true)
	var started := wsd.start({
		"room/scene.glb": GlbBuilder.space({"lobby": [0, 0, 0]}, []),
		"room/space.json": JSON.stringify({
			"format": "webspace/1", "title": "Room", "scene": {"url": "scene.glb"}, "spawn": "lobby", "logic": "logic.json",
		}),
		"room/logic.json": JSON.stringify(logic_json),
		"room/panes/board.json": JSON.stringify(DOC),
		"room/panes/mine.json": JSON.stringify({"format": "webspace-pane/1", "blocks": [{"text": "{{data.q}}"}]}),
		"room/logic/rules.json": JSON.stringify(rules),
	})
	if not started:
		pending("set WSD_BIN to run room tests against a real wsd")
		return
	var visitors: Array[SpaceLogic] = []
	for who: String in ["Ada", "Bo"]:
		var avatar := AvatarController.new()
		avatar.process_mode = Node.PROCESS_MODE_DISABLED
		add_child_autofree(avatar)
		var p := PresenceSync.new()
		p.identity = IdentityStore.new(_store.path_join(who).path_join("seeds.cfg"))
		p.display_name = who
		add_child_autofree(p)
		p.track(avatar)
		var logic := SpaceLogic.new()
		add_child_autofree(logic)
		logic.use(LogicDef.parse(JSON.stringify(logic_json)))
		logic.presence = p
		p.logic_received.connect(logic.handle)
		assert_true(p.join(wsd.manifest("room")))
		visitors.append(logic)
	await _until(func() -> bool: return visitors.all(func(l: SpaceLogic) -> bool:
		return l.status() == SpaceLogic.Status.ON), 10.0)
	var ada := visitors[0]
	var bo := visitors[1]
	var board := PaneModel.make("board", ada)
	assert_true(board.is_visible(), "logic.json starts it shown")
	assert_true(board.press("start", "go"))
	await _until(func() -> bool:
		return not ada.personal_panes().is_empty() and bo.pane_state("board").data.get("who") == "Ada", 10.0)
	assert_eq(ada.personal_panes(), PackedStringArray(["mine"]), "Ada's own pane")
	assert_eq(bo.personal_panes(), PackedStringArray(), "not Bo's")
	assert_eq(bo.pane_state("board").data.get("who"), "Ada", "both see the board's data")
	var mine := PaneModel.make("mine", ada)
	mine.begin()
	assert_eq(mine.fill("{{data.q}}"), "Just for you")
	assert_true(mine.is_personal())
	wsd.stop()


func _until(done: Callable, timeout_s: float) -> void:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while not done.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


## Review U4 and U9: the ring goes once the time is up, and a table with no
## titles heads its columns with the keys as words.
func test_ring_hides_when_time_is_up_and_untitled_columns_read_as_words() -> void:
	var doc := {"format": "webspace-pane/1", "blocks": [
		{"countdown": "question", "seconds": 20},
		{"table": "data.rows", "columns": ["name", "score"]},
	]}
	var r := SpacePanes.parse_document(JSON.stringify(doc).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	var src := Source.new()
	src.timers = {question = {running = true, end_ms = 10_000}}
	var m := PaneModel.make("board", src)
	m.clock = func() -> int: return 1_000
	m.set_document(r.document)
	var view := PaneDocumentView.make(m, true)
	add_child_autofree(view)
	var ring := view.find_children("*", "ProgressRing", true, false)[0] as ProgressRing
	assert_true(ring.visible, "running: the ring shows")
	src.timers = {question = {running = false}}
	view.tick()
	assert_false(ring.visible, "time up: no empty ring")
	var table := view.find_children("*", "DataTable", true, false)[0] as DataTable
	assert_eq(table.columns.map(func(c: Dictionary) -> String: return c.title), ["Name", "Score"])


# The space closing forgets the sheet's pane: the old model must not drive
# it any more (0.2 device check: "Nonexistent function 'begin' in base
# 'Nil'" from PaneSheet._retitle when the old space's model changed).
func test_sheet_clear_forgets_the_model() -> void:
	var r := SpacePanes.parse_document(JSON.stringify(DOC).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	var m := PaneModel.make("board", Source.new())
	m.set_document(r.document)
	var sheet: PaneSheet = add_child_autofree(PaneSheet.new())
	sheet.show_model(m)
	assert_eq(sheet.pane(), "board")
	sheet.clear()
	assert_eq(sheet.pane(), "", "no pane")
	assert_null(sheet.view, "its document is gone")
	assert_false(m.changed.is_connected(sheet._retitle), "the old model no longer retitles it")
	m.changed.emit()  # an update for the old space: nothing happens
	sheet.show_model(m)  # and the sheet takes a pane again
	assert_eq(sheet.pane(), "board")


## Device session 2: a wall pane opens with its title as a heading (beside
## an icon, a line under it); the sheet's header already says it, so the
## sheet leaves those out. The wall keeps them.
func test_sheet_shows_the_title_once() -> void:
	var doc := {format = "webspace-pane/1", title = "Scores", blocks = [
		{row = [{icon = "trophy", size = 40}, {heading = "Scores"}], valign = "center"},
		{divider = ""},
		{text = "Round {{data.round}}"},
	]}
	var r := SpacePanes.parse_document(JSON.stringify(doc).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	var m := PaneModel.make("scores", Source.new())
	m.set_document(r.document)
	assert_eq(m.sheet_blocks().size(), 1, "title row and its line left out")
	assert_eq(m.blocks().size(), 3, "the wall keeps them")
	var sheet: PaneSheet = add_child_autofree(PaneSheet.new())
	sheet.show_model(m)
	await wait_process_frames(1)
	assert_eq(sheet.title_label.text, "Scores", "named once, in the header")
	assert_null(sheet.view.find_child("*Heading*", true, false), "no heading in the sheet")
	var wall := PaneDocumentView.make(m)
	add_child_autofree(wall)
	await wait_process_frames(1)
	assert_gt(wall.content.get_child_count(), 2, "the wall draws all three")
	# Content that only looks like a title stays.
	for block: Dictionary in [
		{"kind": "heading", "text": "Scores", "if": "data.over"},
		{kind = "heading", text = "Final scores"},
		{kind = "row", children = [{kind = "heading", text = "Scores"}, {kind = "button", text = "Next"}]},
	]:
		assert_false(m.repeats_title(block), str(block))
	assert_true(m.repeats_title({kind = "heading", text = " Scores "}))


func test_a_row_too_wide_for_the_sheet_wraps() -> void:
	var r := SpacePanes.parse_document(JSON.stringify(TOASTS).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	var m := PaneModel.make("toasts", Source.new())
	m.set_document(r.document)
	var view := PaneDocumentView.make(m, true)
	var box := Control.new()
	box.size = Vector2(Ui.dp(UiTokens.SIDE_SHEET_COMPACT) - Ui.dp(UiTokens.SPACE_XL) * 2.0, 600)
	add_child_autofree(box)
	box.add_child(view)
	await wait_process_frames(3)
	var rows: Array = []
	for c in view.find_children("*", "Container", true, false):
		if c is WrapRow:
			rows.append(c)
	assert_eq(rows.size(), 1)
	assert_lte(view.get_combined_minimum_size().x, box.size.x, "no wider than the sheet")
	assert_gt((rows[0] as WrapRow).lines.size(), 1, "the four buttons take two lines")
