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
##     Snackbar.from_source("Plaza", "The fountain is off")
##
## A message from a space's logic (v0.2 M10.11) carries the space's name
## above it, so a space can never pass its words off as the app's, and a
## space can queue at most SOURCE_QUEUE of them: a burst is cut, not
## spread over the next minute.

signal action_pressed
signal dismissed

const SHORT := 2.5
const LONG := 4.0
## Width limits in dp.
const MIN_WIDTH := 288.0
const MAX_WIDTH := 560.0
const MARGIN := 16.0
## Messages one source may have waiting; more are dropped.
const SOURCE_QUEUE := 2

static var _queue: Array[Snackbar] = []
static var _current: Snackbar

var label: Label
## Who is speaking (a space's name) above the text; hidden for the app.
var source_label: Label
var source := ""
var action_button: Button
var duration := LONG
var _timer: SceneTreeTimer
var _leaving := false
var _dragging := false
var _leave_after_drag := false


## Queues `text` with an optional action button. `urgent` replaces the one
## showing now (for replies to what the person just did).
static func say(text: String, action := "", on_action := Callable(), duration := LONG, urgent := false,
		from := "") -> Snackbar:
	var s := Snackbar.new()
	s.label.text = text
	s.source = from
	s.source_label.text = from
	s.source_label.visible = from != ""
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


## Queues `text` from `from` (a space's name, shown above it). Returns
## null when that source already has SOURCE_QUEUE messages waiting.
static func from_source(from: String, text: String, duration := LONG) -> Snackbar:
	var waiting := 0
	for q in _queue:
		if is_instance_valid(q) and q.source == from:
			waiting += 1
	if waiting >= SOURCE_QUEUE:
		return null
	return say(text, "", Callable(), duration, false, from)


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
	var words := B.vbox(&"Flush")
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(words)
	source_label = Text.line("", &"CaptionLabel")
	source_label.name = "Source"
	source_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # a space's name
	source_label.visible = false
	words.add_child(source_label)
	label = Text.wrapped("")
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	words.add_child(label)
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
	label.custom_minimum_size.y = Ui.dp(UiTokens.MIN_TOUCH - 8.0 if source == "" else UiTokens.TYPE_BODY * 1.5)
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
	return Vector2.RIGHT if is_open() else Vector2.ZERO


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
