class_name PaneDocumentView
extends PanelContainer
## A pane's document drawn with the kit (v0.2 M11-A), over a PaneModel: on
## the wall (in a SubViewport, PaneSurface) and in the PaneSheet. Blocks
## become kit controls once per document; a refresh only changes their
## text and values, so a quiz round costs no node churn (choices and table
## rows are rebuilt only when their count changes).
##
## `interactive` (the sheet): buttons and answers take taps, clicks and
## keys (1-4 pick an answer, PaneAnswers). On the wall nothing takes input.
##
## Game panes (v0.3 M18.5): an each block builds its blocks once per item and again only
## when the list's length changes; `if` hides a block, `enabled` greys a button. A
## stepper's number lives in the model (input.x, PaneLayout.stepper).

## A press the room can't hear: the owner shows why (a snackbar).
signal note_requested(text: String)
## The controls were built for a new document (the sheet then shows its
## answers, which a long question may have pushed down).
signal built

const RING_DP := 72.0
const RING_COMPACT_DP := 56.0  # in the sheet on a phone
const PROGRESS_DP := 8.0
var model: PaneModel
var interactive := false
var pinned := false  ## Only the sheet footer's blocks ("pin": "bottom"), or the rest.
var content: VBoxContainer
var _drawn: Variant = null  # the document the controls were built for
var _updaters: Array[Callable] = []
var _tickers: Array[Callable] = []
var _answers: PaneAnswers


static func make(m: PaneModel, interactive_ := false, pinned_ := false) -> PaneDocumentView:
	var v := PaneDocumentView.new()
	v.model = m
	v.interactive = interactive_
	v.pinned = pinned_
	v.theme_type_variation = &"BarePanel" if interactive_ else &"PanePanel"
	v._answers = PaneAnswers.new(m, interactive_, v._press)
	v._answers.picked.connect(v.refresh)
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
	_answers.clear()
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
	# In the sheet its header names the pane: no title twice.
	for block: Dictionary in (model.sheet_blocks(pinned) if interactive else model.blocks()):
		var c := _laid(block)
		if c:
			content.add_child(c)
	built.emit()


## Headings a step smaller in the sheet on a phone, so a two-line question
## leaves room for its answers. On the wall they keep their size.
func _heading_style() -> StringName:
	if interactive and is_inside_tree() and Ui.is_compact(get_viewport()):
		return &"SubtitleLabel"
	return &"TitleLabel"


## The first answers that can still be picked, or null.
func open_choices() -> Control:
	return _answers.open_grid()


## `block` built and laid out (its pad, align, style), hidden while its
## `if` is false; null for a block this app doesn't know.
func _laid(block: Dictionary) -> Control:
	var c := _block(block)
	return _when(block, PaneLayout.laid_out(block, c, false)) if c else null


func _when(block: Dictionary, c: Control) -> Control:
	var condition := String(block.get("if", ""))
	if condition != "":
		_updaters.append(func() -> void: c.visible = model.truthy(condition))
	return c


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
			var pic := PaneLayout.picture()
			_updaters.append(func() -> void: PaneLayout.show_picture(pic, model.image(model.image_path(block.text))))
			return pic
		"slides":
			var pic := PaneLayout.picture()
			_tickers.append(func() -> void: PaneLayout.show_picture(pic, model.image(model.slide(block))))
			return pic
		"row":
			return _row(block)
		"column":
			var col := B.vbox(PaneLayout.gap_style(block.get("gap", "")))
			for child: Dictionary in block.children:
				var c := _laid(child)
				if c:
					col.add_child(c)
			return col
		"each":
			return _each(block)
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
			var chip := B.data(StatusChip.make("", &"", PaneLayout.badge_tone(block))) as StatusChip  # the space's words
			chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			_updaters.append(func() -> void: chip.text = model.fill(block.text))
			return chip
		"icon":
			return IconImage.of(StringName(block.text), float(block.number), &"accent")
		"stepper":
			var st := PaneLayout.stepper(model, block, interactive)
			_updaters.append(func() -> void: st.set_value(model.input(block.name, block.number), false))
			return st
		"rating":
			var stars := RatingStars.make(int(block.number), model.title())
			_updaters.append(func() -> void: PaneLayout.show_rating(stars, model, block, interactive))
			stars.rated.connect(func(n: int) -> void: _press(block.name, str(n)))
			return stars
		"spacer":
			var gap := Control.new()
			gap.custom_minimum_size.y = Ui.dp(float(block.number))
			gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
			return gap
	return null


## Blocks side by side (PaneLayout.place_in_row shares the width). A row
## wider than its pane wraps onto more lines instead of pushing the pane
## past its width (four buttons on a phone's side sheet, device session 1).
func _row(block: Dictionary) -> WrapRow:
	var row := B.wrap_row(PaneLayout.gap_style(block.get("gap", "")))
	var rest := PaneLayout.rest_share(block.children)
	for child: Dictionary in block.children:
		var c := _block(child)
		if c:
			row.add_child(_when(child, PaneLayout.place_in_row(child, c, rest, PaneLayout.row_valign(block))))
	var left := PaneLayout.leftover_share(block.children)
	if left > 0.0:
		var room := B.spacer()
		room.size_flags_stretch_ratio = left
		row.add_child(room)
	return row


## The blocks once for each item of a list, the item's name bound while
## they fill (PaneModel.enter). Built again only when the length changes.
func _each(block: Dictionary) -> Control:
	var box := B.named(B.vbox(PaneLayout.gap_style(model.document.get("gap", ""))), "Each")
	var built: Array = []  # per item: [updaters, tickers]
	var run := func(ticking: bool) -> void:
		var items := model.each_items(block)
		if not ticking and items.size() != built.size():
			_build_items(box, block, items.size(), built)
		for i in mini(items.size(), built.size()):
			model.enter(block.name, items[i])
			for f: Callable in built[i][1 if ticking else 0]:
				f.call()
			model.leave()
	_updaters.append(run.bind(false))
	if _ticks(block.children):
		_tickers.append(run.bind(true))
	return box


func _build_items(box: Container, block: Dictionary, count: int, built: Array) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	built.clear()
	var outer := [_updaters, _tickers]
	for i in count:
		_updaters = [] as Array[Callable]
		_tickers = [] as Array[Callable]
		for child: Dictionary in block.children:
			var c := _laid(child)
			if c:
				box.add_child(c)
		built.append([_updaters, _tickers])
	_updaters = outer[0]
	_tickers = outer[1]


## True when `blocks` hold something that moves by itself.
static func _ticks(blocks: Array) -> bool:
	return blocks.any(func(b: Dictionary) -> bool:
		return b.kind in ["countdown", "slides"] or _ticks(b.children))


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


func _button(block: Dictionary) -> Button:
	var b := B.button("", PaneLayout.button_look(block))
	B.data(b)
	b.focus_mode = Control.FOCUS_ALL if interactive else Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var value := {text = ""}
	var enabled := String(block.get("enabled", ""))
	_updaters.append(func() -> void:
		b.text = model.fill(block.text)
		b.disabled = not model.truthy(enabled)
		value.text = model.fill(block.value))
	b.pressed.connect(func() -> void: _press(block.name, value.text))
	return b


func _choices(block: Dictionary) -> Control:
	var grid := _answers.grid_for(block)
	var enabled := String(block.get("enabled", ""))
	_updaters.append(func() -> void: _answers.fill(grid, block, model.truthy(enabled)))
	return grid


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
	if _answers.key(k.keycode):
		get_viewport().set_input_as_handled()
