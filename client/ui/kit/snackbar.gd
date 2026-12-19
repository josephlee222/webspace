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
## above it, so a space can never pass its words off as the app's.
##
## Notices (v0.3.1 review: they covered the interact button and the
## thumbs): a space's messages and nudges about the space (notice()) drop
## in under the app's top bar instead (UiStack.top_clearance), at most
## MAX_NOTICES at once, newest first. A new one sends the oldest away, so a
## burst is cut, not spread over the next minute.

signal action_pressed
signal dismissed

const SHORT := 2.5
const LONG := 4.0
## Width limits in dp.
const MIN_WIDTH := 288.0
const MAX_WIDTH := 560.0
const MARGIN := 16.0
## Notices shown at once under the top bar.
const MAX_NOTICES := 2
## Gap between stacked notices, and under the bar, in dp.
const NOTICE_GAP := 8.0

static var _queue: Array[Snackbar] = []
static var _current: Snackbar
static var _notices: Array[Snackbar] = []  # newest first

var label: Label
## Who is speaking (a space's name) above the text; hidden for the app.
var source_label: Label
var source := ""
## Under the top bar (a notice) rather than at the bottom.
var at_top := false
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
	var s := _make(text, action, on_action, duration, from)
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


static func _make(text: String, action: String, on_action: Callable, duration: float, from: String) -> Snackbar:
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
	return s


## Shows `text` from `from` (a space's name, shown above it) as a notice.
static func from_source(from: String, text: String, duration := LONG) -> Snackbar:
	return notice(text, "", Callable(), duration, from)


## Shows a notice under the top bar at once: a space's message (`from` its
## name) or a nudge about the space. The oldest of MAX_NOTICES leaves.
static func notice(text: String, action := "", on_action := Callable(), duration := LONG, from := "") -> Snackbar:
	var s := _make(text, action, on_action, duration, from)
	s.at_top = true
	var live := notices()
	while live.size() >= MAX_NOTICES:
		live.pop_back().leave()
	_notices = live
	_notices.push_front(s)
	UiStack.host(UiStack.Layer.SNACKBAR).add_child(s)
	_place_notices()
	return s


## The snackbar showing now at the bottom, or null.
static func current() -> Snackbar:
	return _current if is_instance_valid(_current) else null


## The notices showing under the top bar, newest first.
static func notices() -> Array[Snackbar]:
	return _notices.filter(func(n: Snackbar) -> bool: return is_instance_valid(n) and n.is_open())


## Drops the queue and removes the ones showing (tests, leaving a space).
static func clear_all() -> void:
	for s in _queue:
		s.free()
	_queue.clear()
	if is_instance_valid(_current):
		_current.queue_free()
	_current = null
	for n in _notices:
		if is_instance_valid(n):
			n.queue_free()
	_notices.clear()


## Stacks the notices again, newest at the top: older ones finish coming
## in first (their slide would undo the move).
static func _place_notices() -> void:
	for i in _notices.size():
		var n := _notices[i]
		if is_instance_valid(n) and n.is_inside_tree():
			if i > 0 and not n._leaving:
				Motion.finish_now(n)
			n._place()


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
	Motion.show(self, Motion.Kind.DROP if at_top else Motion.Kind.RISE)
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
	if self in _notices:
		_notices.erase(self)
		_place_notices.call_deferred()  # the rest move up
	queue_free()


## Bottom centre: full width less margins on phones, fitted to the text on
## desktop; above the thumb cluster when one is showing. A notice: top
## centre under the bar, fitted to the text everywhere, below the newer
## ones.
func _place() -> void:
	var parent := get_parent_control()
	if parent == null or Motion.is_animating(self) and not _leaving and modulate.a > 0.0:
		return
	var area := parent.size
	var m := Ui.dp(MARGIN)
	var compact := Ui.is_compact(get_viewport()) and not at_top
	var w := minf(area.x - 2.0 * m, Ui.dp(MAX_WIDTH))
	if not compact:
		w = clampf(_natural_width(), Ui.dp(MIN_WIDTH), w)
	# Wrapping labels report their height for the width they get.
	label.custom_minimum_size.x = w - get_theme_stylebox(&"panel").get_minimum_size().x \
		- (action_button.get_combined_minimum_size().x + Ui.dp(UiTokens.SPACE_SM) if action_button.visible else 0.0)
	var h := get_combined_minimum_size().y
	size = Vector2(w, h)
	if at_top:
		var y := UiStack.top_clearance + Ui.dp(NOTICE_GAP)
		for n in _notices:
			if n == self:
				break
			if is_instance_valid(n) and n.is_open():
				y += n.size.y + Ui.dp(NOTICE_GAP)
		position = Vector2((area.x - w) * 0.5, y).round()
		return
	position = Vector2(((area.x - w) * 0.5), area.y - m - UiStack.bottom_clearance - h).round()
