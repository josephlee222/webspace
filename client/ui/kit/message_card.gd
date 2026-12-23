class_name MessageCard
extends PanelContainer
## The one look for short messages: a tone icon, who is speaking (a space's
## name) above the text, a "×3" count when the same words came again, and an
## action. Snackbar (the bottom queue, Undo) and Notice (the top lane) are its
## two placements; both live `duration` seconds, fade out, and go with a
## sideways swipe.
##
## A space's words carry its name above them, so a space can never pass
## its words off as the app's.

signal action_pressed
signal dismissed

const SHORT := 2.5
const LONG := 4.0
## Width limits in dp.
const MIN_WIDTH := 288.0
const MAX_WIDTH := 560.0
const MARGIN := 16.0
const ICON_DP := 20.0
## The tone's icon (none for neutral).
const ICONS := {&"accent": &"info", &"good": &"circle-check", &"warn": &"triangle-alert", &"danger": &"circle-x"}

var label: Label
## Who is speaking (a space's name) above the text; hidden for the app.
var source_label: Label
var source := ""
var action_button: Button
## "×2" when the same message came again.
var count_label: Label
## How many times it came (its count shows from 2).
var repeats := 1
var duration := LONG
var tone := &"neutral":
	set(value):
		tone = value
		_recolor()
var icon: TextureRect
var _row: HBoxContainer
var _life: Timer
var _leaving := false
var _dragging := false
var _leave_after_drag := false


## Fills a new card (`from`: a space's name, its words shown as sent).
func setup(text: String, action: String, on_action: Callable, duration_: float, from: String, tone_ := &"neutral") -> void:
	label.text = text
	source = from
	source_label.text = from
	source_label.visible = from != ""
	if from != "":  # a space's own words: shown as sent, never looked up
		B.data(label)
	duration = duration_
	tone = tone_
	if action != "":
		action_button.text = action
		action_button.visible = true
		if on_action.is_valid():
			action_pressed.connect(on_action)


func _init() -> void:
	theme_type_variation = &"Snackbar"
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_row = B.hbox(&"sm")
	add_child(_row)
	icon = TextureRect.new()
	icon.name = "Icon"
	icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.visible = false
	_row.add_child(icon)
	var words := B.vbox(&"none")
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	_row.add_child(words)
	source_label = Text.line("", &"caption")
	source_label.name = "Source"
	source_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # a space's name
	source_label.visible = false
	words.add_child(source_label)
	label = Text.wrapped("")
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	words.add_child(label)
	count_label = Text.caption("")
	count_label.name = "Count"
	count_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	count_label.visible = false
	_row.add_child(count_label)
	_life = Timer.new()
	_life.name = "Life"
	_life.one_shot = true
	_life.timeout.connect(leave)
	add_child(_life)
	action_button = Button.new()
	action_button.name = "Action"
	B.look_of(action_button, &"plain", &"accent")
	action_button.focus_mode = Control.FOCUS_ALL
	action_button.visible = false
	action_button.pressed.connect(func() -> void:
		action_pressed.emit()
		leave())
	_row.add_child(action_button)


func _ready() -> void:
	UiStack.track(self, UiStack.Layer.SNACKBAR, false)
	B.height(label, UiTokens.MIN_TOUCH - 8.0 if source == "" else UiTokens.TYPE_BODY * 1.5)
	B.size(action_button, 64, UiTokens.MIN_TOUCH)
	Bind.on(self, Ui.colors_changed, _recolor)
	_recolor()
	get_viewport().size_changed.connect(_place)
	UiStack.changed.connect(_place)
	# A wrapped label knows its height after one layout pass at its width,
	# so lay out invisibly for a frame, then come in from the final place.
	visible = true
	modulate.a = 0.0
	_place()
	await get_tree().process_frame
	if _leaving or not is_inside_tree():
		return
	_place()
	var coming := _arrive()
	if coming:  # what moved around it while it came in (_place waits for that)
		coming.finished.connect(_place, CONNECT_DEFERRED)
	_life.start(duration + Motion.STANDARD)
	_life.paused = _waiting()


## Comes into view at its place (a placement may wait instead).
func _arrive() -> Tween:
	return Motion.show(self, Motion.Kind.RISE)


## Its time stands still (a notice behind the front one).
func _waiting() -> bool:
	return false


func _recolor() -> void:
	if icon == null:
		return
	icon.visible = ICONS.has(tone)
	if icon.visible:
		icon.texture = Ui.icon(ICONS[tone], ICON_DP, Ui.tone(tone, &"fill"))


## The same message came again: count it and give it its full time.
func repeat() -> void:
	repeats += 1
	count_label.text = "×%d" % repeats
	count_label.visible = true
	if _life.is_inside_tree() and not _life.is_stopped():
		_life.start(duration)


func is_open() -> bool:
	return visible and not _leaving


## Fades out, then frees itself (_gone).
func leave() -> void:
	if _dragging:
		_leave_after_drag = true  # its time ran out under the finger
		return
	if _leaving:
		return
	_leaving = true
	var tween := Motion.hide(self, Motion.Kind.FADE, Motion.STANDARD) if is_inside_tree() else null
	if tween:
		tween.finished.connect(_gone)
	else:
		_gone()


## Swipe sideways to dismiss (DragDismiss, through TouchScroller). It
## fades with the distance.
func drag_close_direction() -> Vector2:
	return Vector2.RIGHT if is_open() and _row.visible else Vector2.ZERO


func drag_both_ways() -> bool:
	return true


func drag_moved(shift: Vector2) -> void:
	if not is_open():
		return
	_dragging = true
	var along := DragDismiss.follow(self, Vector2.RIGHT, shift, true)
	modulate.a = clampf(1.0 - absf(along) / maxf(size.x, 1.0), 0.2, 1.0)


func drag_released(shift: Vector2, velocity: Vector2) -> void:
	_dragging = false
	if not is_open():
		return
	var close_it := DragDismiss.closes(self, Vector2.RIGHT, shift.x, velocity.x, true)
	var tween := DragDismiss.release(self, Vector2.RIGHT, shift.x, velocity.x, close_it)
	if close_it:
		_leaving = true
		if tween:
			tween.finished.connect(_gone)
		else:
			_gone()
	elif _leave_after_drag:
		_leave_after_drag = false
		leave()


## Gone from the screen: placements drop it from their lists first.
func _gone() -> void:
	dismissed.emit()
	queue_free()


## Places it (Snackbar: bottom centre; Notice: the top lane).
func _place() -> void:
	pass


## The width that fits the message on one line.
func _natural_width() -> float:
	var font := label.get_theme_font(&"font")
	var text_w := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size(&"font_size")).x
	var extra := get_theme_stylebox(&"panel").get_minimum_size().x + Ui.dp(4)
	if action_button.visible:
		extra += action_button.get_combined_minimum_size().x + Ui.dp(UiTokens.SPACE_SM)
	if icon.visible:
		extra += Ui.dp(ICON_DP + UiTokens.SPACE_SM)
	return ceilf(text_w + extra)


## The height at width `w` (wrapped text reports its height for the
## width it gets).
func _height_at(w: float) -> float:
	var beside := action_button.get_combined_minimum_size().x + Ui.dp(UiTokens.SPACE_SM) if action_button.visible else 0.0
	if icon.visible:
		beside += Ui.dp(ICON_DP + UiTokens.SPACE_SM)
	label.custom_minimum_size.x = w - get_theme_stylebox(&"panel").get_minimum_size().x - beside
	return get_combined_minimum_size().y
