class_name PaneDocumentView
extends PanelContainer
## A pane's document drawn with the kit (v0.2 M11-A), over a PaneModel: on
## the wall (in a SubViewport, PaneSurface) and in the PaneSheet. Blocks
## become kit controls once per document; a refresh only changes their
## text and values, so a quiz round costs no node churn (choices and table
## rows are rebuilt only when their count changes).
##
## `interactive` (the sheet): buttons and answers take taps, clicks and
## keys (1-4 pick an answer). On the wall nothing takes input.

## A press the room can't hear: the owner shows why (a snackbar).
signal note_requested(text: String)
## The controls were built for a new document (the sheet then shows its
## answers, which a long question may have pushed down).
signal built

const RING_DP := 72.0
const RING_COMPACT_DP := 56.0  # in the sheet on a phone
const IMAGE_DP := 120.0
const PROGRESS_DP := 8.0
const COLUMN_DP := 120.0
const ANSWER_KEYS := [KEY_1, KEY_2, KEY_3, KEY_4]
var model: PaneModel
var interactive := false
var content: VBoxContainer
var _drawn: Variant = null  # the document the controls were built for
var _updaters: Array[Callable] = []
var _tickers: Array[Callable] = []
## Answers picked here before the room says (choices without `selected`).
var _picked := {}
var _answer_blocks: Array[Dictionary] = []
var _answer_grids: Array[GridContainer] = []


static func make(m: PaneModel, interactive_ := false) -> PaneDocumentView:
	var v := PaneDocumentView.new()
	v.model = m
	v.interactive = interactive_
	v.theme_type_variation = &"BarePanel" if interactive_ else &"PanePanel"
	return v


func _init() -> void:
	name = "PaneDocument"
	clip_contents = true
	content = B.named(B.vbox(&"Loose"), "Blocks")
	add_child(content)


func _ready() -> void:
	set_process_unhandled_key_input(interactive)
	model.changed.connect(refresh)
	if interactive:
		InputMode.changed.connect(_on_input_mode)  # key hints come and go
	refresh()


## Draws the model's values (and builds the controls for a new document).
func refresh() -> void:
	if not is_same(_drawn, model.document):
		_build()
	model.begin()
	for u in _updaters:
		u.call()
	tick()


func _on_input_mode(_kind: int) -> void:
	refresh()


## Moves countdowns and slides on (four times a second while shown).
func tick() -> void:
	for t in _tickers:
		t.call()


## True when the document has something that changes by itself.
func ticks() -> bool:
	return not _tickers.is_empty()


func _build() -> void:
	_drawn = model.document
	_updaters.clear()
	_tickers.clear()
	_answer_blocks.clear()
	_answer_grids.clear()
	_picked.clear()
	for c in content.get_children():
		c.queue_free()
	if model.document.is_empty():
		# The problem is already in words (SpacePanes): shown as given.
		var note := Text.muted(model.problem if model.problem != "" else tr("Loading…"))
		note.name = "Note"
		if model.problem != "":
			B.data(note)
		content.add_child(note)
		return
	var gap := PaneLayout.gap_style(model.document.get("gap", ""))
	content.theme_type_variation = StringName(String(gap) + "VBox") if gap != &"" else &""
	for block: Dictionary in model.blocks():
		var c := _block(block)
		if c:
			content.add_child(PaneLayout.laid_out(block, c, false))
	built.emit()


## Headings a step smaller in the sheet on a phone, so a two-line question
## leaves room for its answers. On the wall they keep their size.
func _heading_style() -> StringName:
	if interactive and is_inside_tree() and Ui.is_compact(get_viewport()):
		return &"SubtitleLabel"
	return &"TitleLabel"


## The first answers that can still be picked, or null.
func open_choices() -> Control:
	for at in _answer_blocks.size():
		if not model.revealed(_answer_blocks[at]):
			return _answer_grids[at]
	return null


func _block(block: Dictionary) -> Control:
	match String(block.kind):
		"heading":
			var l := _label(&"TitleLabel")
			_updaters.append(func() -> void:
				l.text = model.fill(block.text)
				l.theme_type_variation = _heading_style())
			return l
		"text":
			var t := MarkdownText.make()
			_updaters.append(func() -> void: t.set_markdown(model.fill(block.text, true)))
			return t
		"image":
			var pic := _picture()
			_updaters.append(func() -> void: _show(pic, model.image(model.image_path(block.text))))
			return pic
		"slides":
			var pic := _picture()
			_tickers.append(func() -> void: _show(pic, model.image(model.slide(block))))
			return pic
		"row":
			return _row(block)
		"column":
			var col := B.vbox(PaneLayout.gap_style(block.get("gap", "")))
			for child: Dictionary in block.children:
				var c := _block(child)
				if c:
					col.add_child(PaneLayout.laid_out(child, c, false))
			return col
		"button":
			return _button(block)
		"choices":
			return _choices(block)
		"countdown":
			var ring := ProgressRing.new()
			ring.size_dp = RING_COMPACT_DP if _heading_style() == &"SubtitleLabel" else RING_DP
			ring.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			ring.accessibility_name = tr("Time left")
			_tickers.append(func() -> void:
				var c := model.countdown(block)
				ring.visible = c.running  # time up: no empty ring left behind
				ring.value = c.fraction
				ring.text = PaneModel.countdown_text(c.left) if c.running else "")
			return ring
		"progress":
			var bar := LinearProgress.new()
			bar.height_dp = PROGRESS_DP
			_updaters.append(func() -> void: bar.value = model.progress(block))
			return bar
		"table":
			var cols: Array = []
			var titles: PackedStringArray = block.get("titles", PackedStringArray())
			for i in block.items.size():
				var key: String = block.items[i]
				cols.append({title = titles[i] if i < titles.size() else key.capitalize(), expand = true})  # a key reads as a word
			var table := DataTable.make(cols)
			table.empty_text = ""
			_updaters.append(func() -> void: table.set_rows(model.rows(block)))
			return table
		"divider":
			return _divider(block)
		"badge":
			var chip := StatusChip.make("", &"", PaneLayout.badge_tone(block))
			chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			_updaters.append(func() -> void: chip.text = model.fill(block.text))
			return chip
		"icon":
			return IconImage.of(StringName(block.text), float(block.number), &"accent")
		"spacer":
			var gap := Control.new()
			gap.custom_minimum_size.y = Ui.dp(float(block.number))
			gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
			return gap
	return null


## Blocks side by side (PaneLayout.place_in_row shares the width).
func _row(block: Dictionary) -> HBoxContainer:
	var row := B.hbox(PaneLayout.gap_style(block.get("gap", "")))
	var rest := PaneLayout.rest_share(block.children)
	for child: Dictionary in block.children:
		var c := _block(child)
		if c:
			row.add_child(PaneLayout.place_in_row(child, c, rest, block.get("valign", "")))
	var left := PaneLayout.leftover_share(block.children)
	if left > 0.0:
		var room := B.spacer()
		room.size_flags_stretch_ratio = left
		row.add_child(room)
	return row


## A line across; with text, the text sits in the middle of it.
func _divider(block: Dictionary) -> Control:
	if block.text == "":
		return B.named(HSeparator.new(), "Divider")
	var line := B.named(B.hbox(&"Cozy"), "TitledDivider")
	var label := _label(&"CaptionLabel")
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_updaters.append(func() -> void: label.text = model.fill(block.text))
	line.add_child(B.align(B.expand(HSeparator.new()), &"fill", &"center"))
	line.add_child(B.align(label, &"center", &"center"))
	line.add_child(B.align(B.expand(HSeparator.new()), &"fill", &"center"))
	return line


func _label(style: StringName) -> Label:
	var l := Text.wrapped("", style)
	B.data(l)
	return l


func _picture() -> Thumbnail:
	var pic := Thumbnail.make()
	pic.fit = Thumbnail.Fit.CONTAIN
	pic.fallback_icon = &"image"
	pic.custom_minimum_size.y = Ui.dp(IMAGE_DP)
	B.expand(pic, true)
	return pic


static func _show(pic: Thumbnail, tex: Texture2D) -> void:
	if tex != pic.texture:
		pic.texture = tex


func _button(block: Dictionary) -> Button:
	var b := B.button("", &"AccentButton")
	B.data(b)
	b.focus_mode = Control.FOCUS_ALL if interactive else Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var value := {text = ""}
	_updaters.append(func() -> void:
		b.text = model.fill(block.text)
		value.text = model.fill(block.value))
	b.pressed.connect(func() -> void: _press(block.name, value.text))
	return b


func _choices(block: Dictionary) -> Control:
	var grid := B.grid(int(block.number))
	grid.name = "Choices"
	_answer_blocks.append(block)
	_answer_grids.append(grid)
	_updaters.append(_fill_choices.bind(grid, block, _answer_blocks.size() - 1))
	return grid


func _fill_choices(grid: GridContainer, block: Dictionary, at: int) -> void:
	var items := model.choices(block)
	var revealed := model.revealed(block)
	var key: String = block.name
	if grid.get_child_count() != items.size():
		for c in grid.get_children():
			c.free()
		for i in items.size():
			var b := ChoiceButton.make(i, "")
			B.expand(b)
			b.custom_minimum_size.x = Ui.dp(COLUMN_DP)
			b.clickable = interactive
			b.chosen.connect(_choose.bind(at))
			grid.add_child(b)
	# Until the room says what was picked, the pick made here shows.
	var said := items.any(func(it: Dictionary) -> bool: return it.state != ChoiceButton.State.NORMAL)
	for i in items.size():
		var b := grid.get_child(i) as ChoiceButton
		var item: Dictionary = items[i]
		b.label.text = item.text
		b.set_meta(&"value", item.value)
		var st: ChoiceButton.State = item.state
		if not said and _picked.get(key) == item.value:
			st = ChoiceButton.State.CHOSEN
		b.state = st
		b.clickable = interactive and not revealed
		b.key_hint = interactive and not revealed and InputMode.current != InputMode.Kind.TOUCH


func _choose(i: int, at: int) -> void:
	var grid := _answer_grids[at]
	var block := _answer_blocks[at]
	if i >= grid.get_child_count():
		return
	var value: String = grid.get_child(i).get_meta(&"value", "")
	if _press(block.name, value):
		_picked[String(block.name)] = value
		refresh()


func _press(button: String, value: String) -> bool:
	if not interactive:
		return false
	if model.press(button, value):
		return true
	var why := model.note()
	note_requested.emit(why if why != "" else tr("The space didn't take that"))
	return false


## 1-4 pick an answer of the first open question.
func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or not is_visible_in_tree():
		return
	var i := ANSWER_KEYS.find(k.keycode)
	if i < 0:
		return
	for at in _answer_blocks.size():
		if not model.revealed(_answer_blocks[at]) and i < _answer_grids[at].get_child_count():
			_choose(i, at)
			get_viewport().set_input_as_handled()
			return
