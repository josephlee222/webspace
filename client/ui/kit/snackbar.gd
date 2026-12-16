class_name Snackbar
extends PanelContainer
## A short message with an optional action (UI kit 2, K1): "Bookmark
## removed · Undo", "Connection lost · Retry", "Press Back again to leave".
## Sits at the bottom centre, above the thumb cluster in a space
## (UiStack.bottom_clearance), and leaves after `duration`. Messages queue
## and show one at a time; an urgent one replaces the current one at once.
## Back does not close it (it never blocks anything).
##
##     Snackbar.say("Bookmark removed", "Undo", func() -> void: Places.add_bookmark(a, t))

signal action_pressed
signal dismissed

const SHORT := 2.5
const LONG := 4.0
## Width limits in dp.
const MIN_WIDTH := 288.0
const MAX_WIDTH := 560.0
const MARGIN := 16.0

static var _queue: Array[Snackbar] = []
static var _current: Snackbar

var label: Label
var action_button: Button
var duration := LONG
var _timer: SceneTreeTimer
var _leaving := false


## Queues `text` with an optional action button. `urgent` replaces the one
## showing now (for replies to what the person just did).
static func say(text: String, action := "", on_action := Callable(), duration := LONG, urgent := false) -> Snackbar:
	var s := Snackbar.new()
	s.label.text = text
	s.duration = duration
	if action != "":
		s.action_button.text = action
		s.action_button.visible = true
		if on_action.is_valid():
			s.action_pressed.connect(on_action)
	if urgent and is_instance_valid(_current):
		# The old one fades out on its own while the new one comes in.
		var old := _current
		_current = null
		old.leave()
		_queue.push_front(s)
		_next()
	else:
		_queue.append(s)
		if not is_instance_valid(_current):
			_next()
	return s


## The snackbar showing now, or null.
static func current() -> Snackbar:
	return _current if is_instance_valid(_current) else null


## Drops the queue and removes the one showing (tests, leaving a space).
static func clear_all() -> void:
	for s in _queue:
		s.free()
	_queue.clear()
	if is_instance_valid(_current):
		_current.queue_free()
	_current = null


static func _next() -> void:
	_current = null
	while not _queue.is_empty():
		var s: Snackbar = _queue.pop_front()
		if is_instance_valid(s):
			_current = s
			UiStack.host(UiStack.Layer.SNACKBAR).add_child(s)
			return


func _init() -> void:
	name = "Snackbar"
	theme_type_variation = &"Snackbar"
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var row := HBoxContainer.new()
	add_child(row)
	label = Text.wrapped("")
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	action_button = Button.new()
	action_button.name = "Action"
	action_button.theme_type_variation = &"TextButton"
	action_button.focus_mode = Control.FOCUS_ALL
	action_button.visible = false
	action_button.pressed.connect(func() -> void:
		action_pressed.emit()
		leave())
	row.add_child(action_button)


func _ready() -> void:
	UiStack.track(self, UiStack.Layer.SNACKBAR, false)
	label.custom_minimum_size.y = Ui.dp(40)
	action_button.custom_minimum_size = Vector2(Ui.dp(64), Ui.dp(UiTokens.MIN_TOUCH))
	get_viewport().size_changed.connect(_place)
	UiStack.changed.connect(_place)
	# A wrapped label knows its height after one layout pass at its width,
	# so lay out invisibly for a frame, then rise in from the final place.
	visible = true
	modulate.a = 0.0
	_place()
	await get_tree().process_frame
	if _leaving or not is_inside_tree():
		return
	_place()
	Motion.show(self, Motion.Kind.RISE)
	_timer = get_tree().create_timer(duration + Motion.STANDARD)
	_timer.timeout.connect(leave)


func is_open() -> bool:
	return visible and not _leaving


## Fades out, then the next queued message shows.
func leave() -> void:
	if _leaving:
		return
	_leaving = true
	var tween := Motion.hide(self, Motion.Kind.FADE, Motion.STANDARD) if is_inside_tree() else null
	if tween:
		tween.finished.connect(_gone)
	else:
		_gone()


## The width that fits the message on one line.
func _natural_width() -> float:
	var font := label.get_theme_font(&"font")
	var text_w := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size(&"font_size")).x
	var extra := get_theme_stylebox(&"panel").get_minimum_size().x + Ui.dp(4)
	if action_button.visible:
		extra += action_button.get_combined_minimum_size().x + Ui.dp(UiTokens.SPACE_SM)
	return ceilf(text_w + extra)


func _gone() -> void:
	dismissed.emit()
	if _current == self:
		_next()
	queue_free()


## Bottom centre: full width less margins on phones, fitted to the text on
## desktop; above the thumb cluster when one is showing.
func _place() -> void:
	var parent := get_parent_control()
	if parent == null or Motion.is_animating(self) and not _leaving and modulate.a > 0.0:
		return
	var area := parent.size
	var m := Ui.dp(MARGIN)
	var compact := Ui.is_compact(get_viewport())
	var w := minf(area.x - 2.0 * m, Ui.dp(MAX_WIDTH))
	if not compact:
		w = clampf(_natural_width(), Ui.dp(MIN_WIDTH), w)
	# Wrapping labels report their height for the width they get.
	label.custom_minimum_size.x = w - get_theme_stylebox(&"panel").get_minimum_size().x \
		- (action_button.get_combined_minimum_size().x + Ui.dp(UiTokens.SPACE_SM) if action_button.visible else 0.0)
	var h := get_combined_minimum_size().y
	size = Vector2(w, h)
	position = Vector2(((area.x - w) * 0.5), area.y - m - UiStack.bottom_clearance - h).round()
