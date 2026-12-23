class_name ListRow
extends Card
## One row of a list (UI kit 2): a leading icon, avatar or thumbnail, a title
## with an optional subtitle, and a trailing chevron, value, switch or button.
## Tap emits `pressed`; a 500 ms hold or right click emits `long_pressed` (the
## row's menu). History, people, settings and licences use it.
##
##     var row := ListRow.make("Plaza", "webspace.cat2.link · 2 min ago", &"history")
##     row.add_chevron()
##     row.pressed.connect(...)
##     row.add_swipe_action(&"trash-2", "Remove", remove, true)
##
## Swipe actions sit behind the row: swipe it left to show them, tap one, or
## swipe back or tap the row to close. Keep each one in the row's long-press
## menu too: keyboards, gamepads and screen readers use that.

const ICON_DP := 20.0

var leading: Control
var title_label: Label
var subtitle_label: Label
var trailing: HBoxContainer
var _box: HBoxContainer
var _icon_name := &""
## Swipe actions behind the row (null until the first one is added).
var swipe_box: HBoxContainer
var _offset := 0.0  # how far the content is slid left (canvas units)
var _drag_from := Vector2.ZERO
var _drag_start_offset := 0.0
var _dragging := false
var _swiping := false
var _snap: Tween


static func make(title: String, subtitle := "", icon_name := &"") -> ListRow:
	var r := ListRow.new()
	r.title = title
	r.subtitle = subtitle
	if icon_name != &"":
		r.set_icon(icon_name)
	return r


func _init() -> void:
	super()
	theme_type_variation = &"ListRow"
	_box = HBoxContainer.new()
	B.spacing(_box, &"lg")
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)
	var text := VBoxContainer.new()
	text.name = "Text"
	B.spacing(text, &"xxs")
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(text)
	title_label = Text.line("")
	text.add_child(title_label)
	subtitle_label = Text.line("", &"caption")
	subtitle_label.visible = false
	text.add_child(subtitle_label)
	trailing = HBoxContainer.new()
	trailing.name = "Trailing"
	trailing.mouse_filter = Control.MOUSE_FILTER_PASS
	_box.add_child(trailing)
	mouse_entered.connect(func() -> void:
		_hover = true
		_restyle())
	mouse_exited.connect(func() -> void:
		_hover = false
		_restyle())
	sort_children.connect(_apply_offset)


func _ready() -> void:
	_refresh()


## The chosen row of a master list (settings sections in two panes):
## tinted with the accent until another row is chosen.
var selected := false:
	set(v):
		selected = v
		_restyle()
var _hover := false


func _restyle() -> void:
	if selected:
		theme_type_variation = &"ListRowSelected"
	else:
		theme_type_variation = &"ListRowHover" if _hover and clickable else &"ListRow"


var title: String:
	get:
		return title_label.text
	set(value):
		title_label.text = value
		accessibility_name = value

var subtitle: String:
	get:
		return subtitle_label.text
	set(value):
		subtitle_label.text = value
		subtitle_label.visible = value != ""
		_refresh()


## Lets a long title take more lines instead of ending in "…".
func wrap_title() -> void:
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	title_label.clip_text = false


## A leading icon from res://ui/icons.
func set_icon(icon_name: StringName) -> void:
	_icon_name = icon_name
	var t := TextureRect.new()
	t.name = "Icon"
	t.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	t.modulate = Ui.color(&"text2")
	set_leading(t)
	_refresh()


## Any leading control (an avatar dot, a thumbnail).
func set_leading(c: Control) -> void:
	if leading:
		leading.queue_free()
	leading = c
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(c)
	_box.move_child(c, 0)


## A leading picture: `texture` when known, else `path` loaded through `loader`
## (path, done(Texture2D)) off the main thread, a spinner meanwhile and
## `fallback` when there is none. `dp` square.
func set_picture(texture: Texture2D, path: String, loader: Callable, fallback: StringName, dp: float) -> Thumbnail:
	var pic := Thumbnail.make(Color(0, 0, 0, 0), UiTokens.RADIUS_SM)
	pic.name = "Thumb"
	B.size(pic, dp, dp)
	pic.fallback_icon = fallback
	pic.fallback_icon_dp = clampf(dp * 0.5, 16.0, 24.0)
	set_leading(pic)
	if texture:
		pic.texture = texture
	elif path != "" and loader.is_valid():
		pic.loading = true
		# A bound method, not a lambda: a row freed before the picture
		# decodes makes the callable invalid, and the loader skips it.
		loader.call(path, pic.loaded)
	return pic


## A control at the end of the row (a switch, a button). Buttons keep
## their own taps; the rest of the row still opens.
func add_trailing(c: Control) -> Control:
	trailing.add_child(c)
	return c


## Muted text at the end ("2 min ago", "Off").
func add_value(text: String) -> Label:
	var l := Text.muted(text)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return add_trailing(l) as Label


## A switch at the end; a tap anywhere on the row flips it.
func add_switch(on := false) -> KitSwitch:
	var sw := KitSwitch.new(on)
	sw.name = "Switch"
	sw.accessibility_name = title
	add_trailing(sw)
	pressed.connect(func() -> void: sw.button_pressed = not sw.button_pressed)
	return sw


## A chevron: the row opens another screen.
func add_chevron() -> TextureRect:
	var t := TextureRect.new()
	t.name = "Chevron"
	B.icon(t, &"chevron-right", 18)
	t.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	t.modulate = Ui.color(&"muted")
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return add_trailing(t) as TextureRect


func _refresh() -> void:
	if not is_inside_tree():
		return
	B.height(self, 64 if subtitle_label.visible else UiTokens.MIN_TOUCH + 4)
	if _icon_name != &"" and leading is TextureRect:
		B.icon(leading, _icon_name, ICON_DP)
		B.width(leading, 24)


## Adds an action revealed by swiping the row left. Returns its button.
func add_swipe_action(icon_name: StringName, label: String, action: Callable, danger := false) -> Button:
	if swipe_box == null:
		swipe_box = HBoxContainer.new()
		swipe_box.name = "SwipeActions"
		swipe_box.alignment = BoxContainer.ALIGNMENT_END
		B.spacing(swipe_box, &"xs")
		swipe_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		swipe_box.visible = false
		clip_contents = true  # the content slides out of the row
		add_child(swipe_box)
		move_child(swipe_box, 0)  # drawn under the row's content
	var b := IconButton.make(icon_name, label, func() -> void:
		close_swipe()
		action.call())
	b.name = label.to_pascal_case()
	b.set_look(&"filled", &"danger" if danger else &"neutral")
	swipe_box.add_child(b)
	return b


func is_swiped_open() -> bool:
	return _offset > 0.0


## Shows the swipe actions (tests, or a caller's own gesture).
func open_swipe() -> void:
	_slide_to(_actions_width())


func close_swipe() -> void:
	_slide_to(0.0)


func _actions_width() -> float:
	if swipe_box == null:
		return 0.0
	return swipe_box.get_combined_minimum_size().x + Ui.dp(UiTokens.SPACE_SM)


func _gui_input(event: InputEvent) -> void:
	if swipe_box and _swipe_input(event):
		accept_event()
		return
	super(event)


## Horizontal drags slide the row; true when the event was used for that.
func _swipe_input(event: InputEvent) -> bool:
	var pressed_ := false
	var released := false
	var at := Vector2.ZERO
	var moved := false
	var st := event as InputEventScreenTouch
	var mb := event as InputEventMouseButton
	if st:
		at = st.position
		pressed_ = st.pressed
		released = not st.pressed
	elif mb and mb.button_index == MOUSE_BUTTON_LEFT and mb.device != InputEvent.DEVICE_ID_EMULATION:
		at = mb.position
		pressed_ = mb.pressed
		released = not mb.pressed
	elif event is InputEventScreenDrag:
		at = (event as InputEventScreenDrag).position
		moved = true
	elif event is InputEventMouseMotion and (event as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_LEFT:
		at = (event as InputEventMouseMotion).position
		moved = true
	else:
		return false
	if pressed_:
		_dragging = true
		_swiping = false
		_drag_from = at
		_drag_start_offset = _offset
		return false  # Card starts its tap and hold as usual
	if moved and _dragging:
		var d := at - _drag_from
		if not _swiping and absf(d.x) > Ui.dp(SLOP_DP) and absf(d.x) > absf(d.y):
			_swiping = true
			_cancel()  # not a tap or a hold
			if _snap:
				_snap.kill()
			swipe_box.visible = true
		if _swiping:
			_set_offset(clampf(_drag_start_offset - d.x, 0.0, _actions_width() * 1.15))
			return true
		return false
	if released and _dragging:
		_dragging = false
		if _swiping:
			_swiping = false
			_slide_to(_actions_width() if _offset > _actions_width() * 0.5 else 0.0)
			return true
		if _offset > 0.0:  # a tap on an open row closes it
			_cancel()
			close_swipe()
			return true
	return false


func _slide_to(target: float) -> void:
	if _snap:
		_snap.kill()
	if target > 0.0:
		swipe_box.visible = true
	if Motion.reduce_motion or not is_inside_tree():
		_set_offset(target)
		return
	_snap = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_snap.tween_method(_set_offset, _offset, target, Motion.FAST)


func _set_offset(v: float) -> void:
	_offset = v
	if swipe_box:
		swipe_box.visible = v > 0.0
	_apply_offset()


func _apply_offset() -> void:
	var box := get_theme_stylebox(&"panel")
	_box.position.x = (box.get_margin(SIDE_LEFT) if box else 0.0) - _offset
