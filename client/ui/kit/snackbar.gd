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
## MAX_NOTICES at once. A new one sends the oldest away, so a burst is cut,
## not spread over the next minute.
##
## They stack (device session 1: two full cards took a third of a phone's
## height): the newest in front, the older ones as card edges peeking out
## under it, which wait (their time stands still) and come forward when
## the front one leaves or is swiped away. The same words again from the
## same source count up on the card that shows them ("×3") instead of
## adding a card.

signal action_pressed
signal dismissed

const SHORT := 2.5
const LONG := 4.0
## Width limits in dp.
const MIN_WIDTH := 288.0
const MAX_WIDTH := 560.0
const MARGIN := 16.0
## Notices kept at once under the top bar: the front one and the ones
## peeking out under it.
const MAX_NOTICES := 3
## How far each card behind the front one shows under it, and how much
## narrower it is each side, in dp; and how much it fades per step back.
const PEEK := 8.0
const PEEK_INSET := 10.0
const PEEK_FADE := 0.25
## A card behind is lit a little, so its edge reads against the front
## card's shadow.
const PEEK_LIGHT := 1.3
## A notice narrower than this wraps under what is in the way instead of
## squeezing beside it, in dp.
const MIN_NOTICE_WIDTH := 200.0
## Wider than any screen: a newer notice blocks its whole row of the lane.
const LANE_WIDE := 100000.0
## Gap between stacked notices, and under the bar, in dp.
const NOTICE_GAP := 8.0

static var _queue: Array[Snackbar] = []
static var _current: Snackbar
static var _notices: Array[Snackbar] = []  # newest first
static var _restack_queued := false

var label: Label
## Who is speaking (a space's name) above the text; hidden for the app.
var source_label: Label
var source := ""
## Under the top bar (a notice) rather than at the bottom.
var at_top := false
var action_button: Button
## "×2" when the same notice came again.
var count_label: Label
## How many times this notice came (its count shows from 2).
var repeats := 1
var duration := LONG
## Behind the front notice: only its edge shows, and its time waits.
var behind := false
var _row: HBoxContainer
var _life: Timer
var _rest := Rect2()  # where a notice sits when not animating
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
	if from != "":  # a space's own words: shown as sent, never looked up
		B.data(s.label)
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
	if action == "":
		for n in notices():
			if n.source == from and n.label.text == text and not n.action_button.visible:
				n.repeat()
				_notices.erase(n)
				_notices.push_front(n)
				_place_notices()
				return n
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
	# Untyped on purpose: a notice freed by its parent (a torn-down screen)
	# is a dead reference here, and a typed parameter can't take one.
	var live: Array[Snackbar] = []
	for n: Variant in _notices:
		if is_instance_valid(n) and (n as Snackbar).is_open():
			live.append(n)
	return live


## Drops the queue and removes the ones showing (tests, leaving a space).
static func clear_all() -> void:
	for s in _queue:
		s.free()
	_queue.clear()
	if is_instance_valid(_current):
		_current.queue_free()
	_current = null
	for n: Variant in _notices:
		if is_instance_valid(n):
			(n as Node).queue_free()
	_notices.clear()


## Stacks the notices again, the newest in front: older ones finish coming
## in first (their slide would undo the move) and wait behind it.
static func _place_notices() -> void:
	_restack_queued = false
	var live := notices()
	for i in range(live.size() - 1, -1, -1):  # oldest first: the front draws last
		var n := live[i]
		var parent := n.get_parent()
		if parent and n.get_index() != parent.get_child_count() - 1:
			n.move_to_front()  # only when out of order: a move redraws
		if i > 0:
			Motion.finish_now(n)
		n._set_behind(i)
	for n in live:
		if n.is_inside_tree():
			n._place()


## _place_notices once, after this frame's changes (however many ask).
static func _restack_later() -> void:
	if not _restack_queued:
		_restack_queued = true
		_place_notices.call_deferred()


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
	_row = row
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
	count_label = Text.caption("")
	count_label.name = "Count"
	count_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	count_label.visible = false
	row.add_child(count_label)
	_life = Timer.new()
	_life.name = "Life"
	_life.one_shot = true
	_life.timeout.connect(leave)
	add_child(_life)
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
	if behind:  # a newer notice came first: wait behind it
		modulate = _behind_tint()
	else:
		Motion.show(self, Motion.Kind.DROP if at_top else Motion.Kind.RISE)
	_life.start(duration + Motion.STANDARD)
	_life.paused = behind


## The same notice came again: count it and give it its full time.
func repeat() -> void:
	repeats += 1
	count_label.text = "×%d" % repeats
	count_label.visible = true
	if _life.is_inside_tree() and not _life.is_stopped():
		_life.start(duration)


## Puts it `index` places behind the front notice (0: the front). Behind,
## its words hide (the card's edge is all that shows) and its time waits;
## coming forward it gets at least SHORT to be read.
func _set_behind(index: int) -> void:
	var was := behind
	behind = index > 0
	_row.visible = not behind
	mouse_filter = Control.MOUSE_FILTER_IGNORE if behind else Control.MOUSE_FILTER_STOP
	if behind:
		set_meta(&"stack_index", index)
		if not _leaving:
			modulate = _behind_tint()
	elif was and not _leaving:
		modulate = Color(1, 1, 1, 1)
	if _life.is_stopped():
		return  # not started yet (_ready starts it)
	_life.paused = behind
	if was and not behind and _life.time_left < SHORT:
		_life.start(SHORT)


func _behind_tint() -> Color:
	var a := clampf(1.0 - PEEK_FADE * float(get_meta(&"stack_index", 1)), 0.2, 1.0)
	return Color(PEEK_LIGHT, PEEK_LIGHT, PEEK_LIGHT, a)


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
	return Vector2.RIGHT if is_open() and not behind else Vector2.ZERO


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
		_restack_later()  # the rest move up
	queue_free()


## Bottom centre of the free area (UiStack.free_area, v0.4.0 R.19): full
## width less margins on phones, fitted to the text on desktop; above the
## thumb cluster when one is showing, and above an open bottom sheet. A
## notice: in the free area's top lane (NoticeLane), fitted to the text,
## beside or under what sits there and under the newer notices.
func _place() -> void:
	var parent := get_parent_control()
	if parent == null or Motion.is_animating(self) and not _leaving and modulate.a > 0.0:
		return
	var area := parent.size
	var free := UiStack.free_area(area)
	var m := Ui.dp(MARGIN)
	var lane := Rect2(free.position.x + m, free.position.y, maxf(free.size.x - 2.0 * m, 0.0), free.size.y)
	var w := minf(lane.size.x, Ui.dp(MAX_WIDTH))
	if at_top:
		if behind:
			_place_behind()
			return
		# Room under it for the edges of the ones behind.
		var peek := Ui.dp(PEEK) * float(maxi(notices().size() - 1, 0))
		var r := NoticeLane.place(lane, UiStack.notice_top if UiStack.notice_top >= 0.0 else free.position.y + Ui.dp(NOTICE_GAP),
			_lane_blockers(), minf(Ui.dp(MIN_NOTICE_WIDTH), w), minf(_natural_width(), w),
			func(at_w: float) -> float: return _height_at(at_w) + peek, Ui.dp(NOTICE_GAP))
		r.size.y -= peek
		# Compared with where it was put, not with `size`: a container
		# can hold its size at its minimum for a frame, and chasing that
		# re-placed the stack in a loop that flooded the message queue.
		var rect := Rect2(r.position.round(), r.size)
		var moved := not rect.is_equal_approx(_rest)
		_rest = rect
		size = rect.size
		position = rect.position
		if moved:  # the ones behind follow it (they only read _rest)
			for n in notices():
				if n.behind:
					n._place_behind()
		return
	if not Ui.is_compact(get_viewport()):
		w = clampf(_natural_width(), minf(Ui.dp(MIN_WIDTH), w), w)
	var h := _height_at(w)
	size = Vector2(w, h)
	var bottom := maxf(area.y - free.end.y, UiStack.bottom_clearance)
	position = Vector2(lane.position.x + (lane.size.x - w) * 0.5, area.y - m - bottom - h).round()


## Behind the front notice: as wide less PEEK_INSET a side per step back,
## as tall, PEEK lower per step, so only its bottom edge shows.
func _place_behind() -> void:
	var live := notices()
	if live.is_empty() or live[0] == self:
		return
	var front: Rect2 = live[0]._rest
	var i := float(get_meta(&"stack_index", 1))
	var inset := Ui.dp(PEEK_INSET) * i
	size = Vector2(maxf(front.size.x - 2.0 * inset, 0.0), front.size.y)
	position = (front.position + Vector2(inset, Ui.dp(PEEK) * i)).round()
	_rest = Rect2(position, size)


## The height at width `w` (wrapped text reports its height for the
## width it gets).
func _height_at(w: float) -> float:
	label.custom_minimum_size.x = w - get_theme_stylebox(&"panel").get_minimum_size().x \
		- (action_button.get_combined_minimum_size().x + Ui.dp(UiTokens.SPACE_SM) if action_button.visible else 0.0)
	return get_combined_minimum_size().y


## What a notice keeps clear of: the HUD's (UiStack.notice_blockers) and
## the newer notices, each across the whole lane so the older ones stack
## under it rather than beside it.
func _lane_blockers() -> Array[Rect2]:
	var out: Array[Rect2] = UiStack.notice_blockers.duplicate()
	for v: Variant in _notices:
		if not is_instance_valid(v):
			continue
		var n := v as Snackbar
		if n == self:
			break
		if n.is_open():
			out.append(Rect2(-LANE_WIDE * 0.5, n.position.y, LANE_WIDE, n.size.y))
	return out
