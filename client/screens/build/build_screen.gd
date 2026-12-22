class_name BuildScreen
extends Screen
## The build view (docs/building.md, mockups "Build view"): building on one
## canvas with the camera turning round it. A canvas's Build prompt opens it
## (AppBuild); Back or Esc returns to walking.
##
## - Back, the canvas's name, Keep a copy, Undo and Redo top left (the
##   walking bar steps aside; the space's stat chips stay under it), the tools
##   (BuildTools) and the colours (PaletteBar, the rest in a PaletteSheet).
## - Keep a copy saves the build as a .vox file or adds it
##   to the person's stamps in Create (BuildKeep); blocks going on and off
##   click (BuildSounds).
## - Shapes from named sizes: a phone held sideways has the tools in a
##   column on the right and 10 colours along the bottom; upright, one row
##   of tools over 7 colours; desktops a column of tools, 10 numbered
##   colours and the keys card (BuildKeys).
## - The rest of the screen is the build: BuildGestures sorts touches and
##   clicks into tap, turn, pinch, pan and paint for the BuildModel. A
##   gamepad moves a cursor with the left stick and places with A.
##
## Args: canvas (the canvas's name).

## Sizes, dp.
const MARGIN_DP := 12.0
const GAP_DP := 8.0
const TOOL_SIDE_DP := 48.0
const TOOL_UP_DP := 52.0
const TOOL_DESK_DP := 56.0
const SWATCH_DP := 34.0
const SWATCH_DESK_DP := 40.0
const CURSOR_DP := 28.0
## A finger moving this far is a drag, not a tap.
const SLOP_DP := 10.0
## Colours in the bar: phone sideways and desktop, phone upright.
const SHOWN_WIDE := 10
const SHOWN_UP := 7
const LEAST_TITLE_DP := 40.0
## A gamepad's cursor crosses the screen's height in this many seconds.
const PAD_CROSS_S := 1.2

enum Shape { PHONE_SIDE, PHONE_UP, DESKTOP }

var shape := Shape.DESKTOP
var top_row: HBoxContainer
var back_button: IconButton
var title_label: Label
var title_pill: Control
var keep_button: IconButton
var keep_menu: Menu
var sounds: BuildSounds
var tools: BuildTools
var palette: PaletteBar
var colours_sheet: PaletteSheet
var keys: BuildKeys
var hint: Label
var pad_cursor: IconImage
var gestures := BuildGestures.new()
var _keys_hidden := false
var _pad_at := Vector2(-1, -1)
var _middle := false
var _row_seen := Rect2(-1, -1, 0, 0)


func make_model() -> ScreenModel:
	return BuildModel.new()


func build() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	back_button = IconButton.make(&"chevron-left", tr("Back to walking (Esc)"), func() -> void: Router.back())
	back_button.name = "Back"
	title_label = B.data(Text.line("")) as Label
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_pill = B.named(B.card(title_label, &"PillCard"), "Title")
	keep_button = IconButton.make(&"download", tr("Keep a copy"), _open_keep)
	keep_button.name = "Keep"
	tools = BuildTools.new()
	top_row = B.named(B.hbox(&"", [back_button, title_pill, keep_button, tools.undo, tools.redo]), "Top") as HBoxContainer
	tools.tool_picked.connect(func(t: BuildModel.Tool) -> void: model.set_tool(t))
	tools.mirror_pressed.connect(func() -> void: model.toggle_mirror())
	tools.undo_pressed.connect(func() -> void: model.undo())
	tools.redo_pressed.connect(func() -> void: model.redo())
	palette = PaletteBar.make(SHOWN_WIDE, SWATCH_DP)
	palette.name = "Palette"
	palette.picked.connect(func(i: int) -> void: model.set_colour(i))
	palette.more_pressed.connect(_open_colours)
	colours_sheet = PaletteSheet.new()
	colours_sheet.picked.connect(func(i: int) -> void: model.set_colour(i))
	keys = BuildKeys.new()
	keys.hide_requested.connect(func() -> void:
		_keys_hidden = true
		_layout())
	# Two set lines: a wrapping label has no height until it has a width.
	hint = Text.outlined("Drag to turn · pinch to zoom\nTap to place · hold, then drag, to paint", &"caption")
	hint.name = "Hint"
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad_cursor = B.named(IconImage.of(&"plus", CURSOR_DP), "PadCursor") as IconImage
	pad_cursor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sounds = BuildSounds.new()
	add_child(sounds)
	B.add(self, [top_row, tools, palette, keys, hint, pad_cursor, colours_sheet])
	gestures.tapped.connect(func(at: Vector2) -> void: model.tap(at))
	gestures.turned.connect(func(px: Vector2) -> void: model.turn(px))
	gestures.zoomed.connect(func(steps: float) -> void: model.zoom(steps))
	gestures.panned.connect(func(px: Vector2) -> void: model.pan(px, get_viewport_rect().size.y))
	gestures.paint_started.connect(func(at: Vector2) -> void:
		Haptics.long_press()
		model.begin_line(at))
	gestures.painted.connect(func(at: Vector2) -> void: model.line_to(at))
	gestures.paint_ended.connect(func() -> void: model.end_line())
	Bind.on(self, model.changed, refresh)
	Bind.on(self, model.sent, func(erased: bool) -> void:
		sounds.play(BuildSounds.Kind.ERASE if erased else BuildSounds.Kind.PLACE))
	Bind.on(self, model.note, func(text: String) -> void: Notice.say(text))
	Bind.on(self, InputMode.changed, func(_k: int) -> void: _layout())
	Bind.on(self, UiStack.changed, _on_stack_changed)
	resized.connect(_layout)
	Ui.scale_changed.connect(func(_s: float) -> void: _layout())


func enter(args: Dictionary) -> void:
	gestures.slop = Ui.dp(SLOP_DP)
	_pad_at = Vector2(-1, -1)
	if not model.open(String(args.get("canvas", ""))):
		model.ended.emit.call_deferred()  # nothing to build on: AppBuild closes the view
	refresh()
	_layout()


func leave() -> void:
	gestures.cancel()
	if colours_sheet.is_open():
		colours_sheet.close()
	if keep_menu and is_instance_valid(keep_menu) and keep_menu.is_open():
		keep_menu.close()
	model.close()


func refresh() -> void:
	title_label.text = model.title
	tools.show_state(model)
	palette.set_colours(model.colours())
	palette.set_selected(model.colour)
	keep_button.disabled = not model.can_keep()


## Places the parts for this screen's shape, by anchors, so a part that
## grows (a longer title, more colours) stays in its corner or centred.
func _layout() -> void:
	if not is_inside_tree():
		return
	var area := size
	var compact := AppState.compact
	shape = Shape.DESKTOP if not compact else (Shape.PHONE_UP if area.y > area.x else Shape.PHONE_SIDE)
	var m := Ui.dp(MARGIN_DP)
	var gap := Ui.dp(GAP_DP)
	var top := _place_top_row(compact, m)
	var beside := m  # what the palette keeps clear at each side
	match shape:
		Shape.PHONE_SIDE:
			tools.arrange(true, 1, TOOL_SIDE_DP, INF, area.y - top - top_row.get_combined_minimum_size().y - gap - m)
			beside += gap + tools.get_combined_minimum_size().x
		Shape.PHONE_UP:
			tools.arrange(false, 1, TOOL_UP_DP, area.x - 2.0 * m)
		Shape.DESKTOP:
			tools.arrange(true, 1, TOOL_DESK_DP)
	var desk := shape == Shape.DESKTOP
	palette.fit(area.x - 2.0 * beside, SHOWN_UP if shape == Shape.PHONE_UP else SHOWN_WIDE, SWATCH_DESK_DP if desk else SWATCH_DP, desk)
	_pin(palette, Control.PRESET_CENTER_BOTTOM, Vector2(0.0, -m))
	var above_palette := m + palette.get_combined_minimum_size().y + gap
	match shape:
		Shape.PHONE_SIDE:
			_pin(tools, Control.PRESET_TOP_RIGHT, Vector2(-m, top + top_row.get_combined_minimum_size().y + gap))
		Shape.PHONE_UP:
			_pin(tools, Control.PRESET_CENTER_BOTTOM, Vector2(0.0, -above_palette))
		Shape.DESKTOP:
			_pin(tools, Control.PRESET_CENTER_RIGHT, Vector2(-m, 0.0))
	var touch := InputMode.current == InputMode.Kind.TOUCH
	keys.visible = shape == Shape.DESKTOP and not touch and not _keys_hidden
	_pin(keys, Control.PRESET_CENTER_LEFT, Vector2(m, 0.0))
	hint.visible = touch
	if shape == Shape.PHONE_SIDE:
		_pin(hint, Control.PRESET_BOTTOM_LEFT, Vector2(m, -above_palette))
	else:
		_pin(hint, Control.PRESET_TOP_LEFT, Vector2(m, top + (top_row.get_combined_minimum_size().y + gap) * 2.0))
	pad_cursor.visible = InputMode.current == InputMode.Kind.PAD
	if _pad_at.x < 0.0:
		_pad_at = area * 0.5
	_place_pad_cursor()


## Back and the title where the walking bar's row was (UiStack.bar_row),
## drawn like it (round discs on phones), so the stat chips under the bar
## stay clear. Returns the row's top.
func _place_top_row(compact: bool, m: float) -> float:
	var side := TitlePill.HEIGHT_DP if compact else Ui.MIN_TOUCH
	for b: IconButton in [back_button, keep_button, tools.undo, tools.redo]:
		b.set_look(&"round_chip" if compact else &"filled")
		b.size_dp = side
	title_pill.custom_minimum_size.y = Ui.dp(side)
	var row := UiStack.bar_row
	_row_seen = row
	var top := UiStack.top_clearance + m  # no bar laid out (tests)
	if row.size.y > 0.0:
		top = row.position.y + (row.size.y - Ui.dp(side)) * 0.5
	title_pill.visible = true
	var room := Text.fit(title_label, size.x - 2.0 * m - top_row.get_combined_minimum_size().x + title_label.get_combined_minimum_size().x)
	title_pill.visible = room >= Ui.dp(LEAST_TITLE_DP)  # "Li…" says nothing
	_pin(top_row, Control.PRESET_TOP_LEFT, Vector2(m, top))
	return top


## Anchors `c` at `preset`, `offset` from it, growing away from the edge.
static func _pin(c: Control, preset: Control.LayoutPreset, offset: Vector2) -> void:
	c.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE)
	c.position += offset


## The walking bar went away (or came back): the top row follows.
func _on_stack_changed() -> void:
	if is_visible_in_tree() and UiStack.bar_row != _row_seen:
		_layout()


## Keep a copy: a .vox file, or one of the person's stamps in Create.
func _open_keep() -> void:
	keep_menu = Menu.make([
		{id = &"vox", text = "Save as a .vox file", icon = &"download"},
		{id = &"stamp", text = "Add to my stamps", icon = &"stamp"},
	], tr("Keep a copy"))
	keep_menu.picked.connect(func(id: StringName) -> void:
		if id == &"vox":
			model.save_vox()
		else:
			model.add_to_stamps())
	keep_menu.open_at(keep_button)


func _open_colours() -> void:
	colours_sheet.show_colours(model.colours(), model.colour)
	colours_sheet.edge = Sheet.Edge.AUTO
	colours_sheet.open()


## Touches and the mouse over the build (the parts take their own).
func _gui_input(event: InputEvent) -> void:
	var now := Time.get_ticks_msec()
	var xf := get_global_transform_with_canvas()
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.canceled:
			gestures.cancel()
		else:
			gestures.touch(t.index, xf * t.position, t.pressed, now)
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		gestures.drag(d.index, xf * d.position, now)
	elif event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION:
		_mouse_button(event as InputEventMouseButton, xf * event.position, now)
	elif event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
		var mm := event as InputEventMouseMotion
		var at := xf * mm.position
		if _middle:
			gestures.mouse_middle(mm.relative, mm.shift_pressed)
		elif mm.button_mask & MOUSE_BUTTON_MASK_LEFT:
			gestures.mouse_drag(at, now)
		model.hover(at)
	else:
		return
	accept_event()


func _mouse_button(mb: InputEventMouseButton, at: Vector2, now: int) -> void:
	match mb.button_index:
		MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.alt_pressed:
				model.pick_at(at)
			else:
				gestures.mouse_left(at, mb.pressed, now)
		MOUSE_BUTTON_MIDDLE:
			_middle = mb.pressed
		MOUSE_BUTTON_WHEEL_UP:
			if mb.pressed:
				model.zoom(1.0)
		MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				model.zoom(-1.0)
		_:
			if mb.pressed and mb.is_action_pressed(InputActions.BUILD_ERASE):
				model.erase_at(at)


## Building keys and pad buttons (Settings > Controls > Building), and the
## number keys for colours. Esc goes to the app (Back).
func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not model.is_open():
		return
	var at := get_global_transform_with_canvas() * _pad_at if InputMode.current == InputMode.Kind.PAD \
		else get_viewport().get_mouse_position()
	var handled := true
	if event.is_action_pressed(InputActions.BUILD_PLACE):
		model.place_at(at)
	elif event.is_action_pressed(InputActions.BUILD_ERASE):
		model.erase_at(at)
	elif event.is_action_pressed(InputActions.BUILD_PICK):
		model.pick_at(at)
	elif event.is_action_pressed(InputActions.BUILD_MIRROR):
		model.toggle_mirror()
	elif event.is_action_pressed(InputActions.BUILD_UNDO, true, true):  # exact: Ctrl+Shift+Z is not undo
		model.undo()
	elif event.is_action_pressed(InputActions.BUILD_REDO, true, true):
		model.redo()
	elif event.is_action_pressed(InputActions.BUILD_COLOUR_NEXT):
		model.step_colour(1)
	elif event.is_action_pressed(InputActions.BUILD_COLOUR_PREV):
		model.step_colour(-1)
	else:
		var colour := BuildKeys.colour_of(event)
		handled = colour > 0
		if handled:
			model.set_colour(colour)
	if handled:
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not model.is_open():
		return
	gestures.update(Time.get_ticks_msec())
	model.process(delta)
	var dir := Input.get_vector(InputActions.MOVE_LEFT, InputActions.MOVE_RIGHT, InputActions.MOVE_FORWARD,
		InputActions.MOVE_BACK)
	if InputMode.current == InputMode.Kind.PAD:
		if dir != Vector2.ZERO:  # the left stick moves the cursor
			_pad_at = (_pad_at + dir * size.y / PAD_CROSS_S * delta).clamp(Vector2.ZERO, size)
			_place_pad_cursor()
			model.hover(get_global_transform_with_canvas() * _pad_at)
	elif dir != Vector2.ZERO:
		model.turn_by_keys(dir, delta)


func _place_pad_cursor() -> void:
	pad_cursor.size = pad_cursor.get_combined_minimum_size()
	pad_cursor.position = _pad_at - pad_cursor.size * 0.5
