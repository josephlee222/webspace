class_name Snackbar
extends MessageCard
## A short message with an optional action at the bottom (UI kit 2, K1):
## "Bookmark removed · Undo", "Connection lost · Retry", "Press Back again
## to leave". Sits at the bottom centre, above the thumb cluster in a space
## (UiStack.bottom_clearance), and leaves after `duration`. Messages queue
## and show one at a time; an urgent one replaces the current one at once.
## Back does not close it (it never blocks anything). Messages about a
## space, and the app's short notes, are Notices in the top lane.
##
##     Snackbar.say("Bookmark removed", "Undo", func() -> void: Places.add_bookmark(a, t))

static var _queue: Array[Snackbar] = []
static var _current: Snackbar


## Queues `text` with an optional action button. `urgent` replaces the one
## showing now (for replies to what the person just did).
static func say(text: String, action := "", on_action := Callable(), duration_ := LONG, urgent := false,
		from := "") -> Snackbar:
	var s := Snackbar.new()
	s.setup(text, action, on_action, duration_, from)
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


## The snackbar showing now at the bottom, or null.
static func current() -> Snackbar:
	return _current if is_instance_valid(_current) else null


## Drops the queue and removes every message showing, notices too (tests,
## leaving a space).
static func clear_all() -> void:
	for s in _queue:
		s.free()
	_queue.clear()
	if is_instance_valid(_current):
		_current.queue_free()
	_current = null
	Notice.clear_all()


static func _next() -> void:
	_current = null
	while not _queue.is_empty():
		var s: Snackbar = _queue.pop_front()
		if is_instance_valid(s):
			_current = s
			UiStack.host(UiStack.Layer.SNACKBAR).add_child(s)
			return


func _init() -> void:
	super()
	name = "Snackbar"


func _gone() -> void:
	if _current == self:
		_next()
	super()


## Bottom centre of the free area (UiStack.free_area, v0.4.0 R.19): full
## width less margins on phones, fitted to the text on desktop; above the
## thumb cluster when one is showing, and above an open bottom sheet.
func _place() -> void:
	var parent := get_parent_control()
	if parent == null or Motion.is_animating(self) and not _leaving and modulate.a > 0.0:
		return
	var area := parent.size
	var free := UiStack.free_area(area)
	var m := Ui.dp(MARGIN)
	var lane_x := free.position.x + m
	var lane_w := maxf(free.size.x - 2.0 * m, 0.0)
	var w := minf(lane_w, Ui.dp(MAX_WIDTH))
	if not Ui.is_compact(get_viewport()):
		w = clampf(_natural_width(), minf(Ui.dp(MIN_WIDTH), w), w)
	var h := _height_at(w)
	size = Vector2(w, h)
	var bottom := maxf(area.y - free.end.y, UiStack.bottom_clearance)
	position = Vector2(lane_x + (lane_w - w) * 0.5, area.y - m - bottom - h).round()
