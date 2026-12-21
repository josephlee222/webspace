class_name Notice
extends MessageCard
## Messages in the top lane (0.4.0 M26.19; v0.3.1 review: at the bottom
## they covered the interact button and the thumbs): a space's messages
## (from_source), nudges about the space (post) and the app's short notes
## ("Link copied", say). They drop in under the app's top bar
## (UiStack.top_clearance) in the free area's top lane (NoticeLane),
## beside or under what sits there, at most MAX_NOTICES at once; a new one
## sends the oldest away, so a burst is cut, not spread over a minute.
## One lane for all of them, so an app note never lands on a space's
## notice (B2: Toast, which this replaces, did).
##
## They stack (device session 1: two full cards took a third of a phone's
## height): the newest in front, the older ones as card edges peeking out
## under it, which wait (their time stands still) and come forward when
## the front one leaves or is swiped away. The same words again from the
## same source count up on the card that shows them ("×3").
##
##     Notice.say("Link copied", &"good")
##     Notice.from_source("Plaza", "The fountain is off")
##     Notice.post("This space was updated", "Reload", reload, Notice.LONG, "Plaza")

## Notices kept at once: the front one and the ones peeking out under it.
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

static var _notices: Array[Notice] = []  # newest first
static var _restack_queued := false

## Behind the front notice: only its edge shows, and its time waits.
var behind := false
var _rest := Rect2()  # where it sits when not animating


## A short note from the app ("Link copied", "Also used for Jump"), in
## a tone (its icon).
static func say(text: String, tone_ := &"neutral") -> Notice:
	return post(text, "", Callable(), SHORT, "", tone_)


## Shows `text` from `from` (a space's name, shown above it).
static func from_source(from: String, text: String, duration_ := LONG) -> Notice:
	return post(text, "", Callable(), duration_, from)


## Shows a notice at once: a space's message (`from` its name), a nudge
## about the space, or an app note. The oldest of MAX_NOTICES leaves.
static func post(text: String, action := "", on_action := Callable(), duration_ := LONG, from := "",
		tone_ := &"neutral") -> Notice:
	if action == "":
		for n in notices():
			if n.source == from and n.label.text == text and not n.action_button.visible:
				n.repeat()
				_notices.erase(n)
				_notices.push_front(n)
				_place_notices()
				return n
	var s := Notice.new()
	s.setup(text, action, on_action, duration_, from, tone_)
	var live := notices()
	while live.size() >= MAX_NOTICES:
		live.pop_back().leave()
	_notices = live
	_notices.push_front(s)
	UiStack.host(UiStack.Layer.SNACKBAR).add_child(s)
	_place_notices()
	return s


## The notices showing, newest first.
static func notices() -> Array[Notice]:
	# Untyped on purpose: a notice freed by its parent (a torn-down screen)
	# is a dead reference here, and a typed parameter can't take one.
	var live: Array[Notice] = []
	for n: Variant in _notices:
		if is_instance_valid(n) and (n as Notice).is_open():
			live.append(n)
	return live


static func clear_all() -> void:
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


func _init() -> void:
	super()
	name = "Notice"


func _arrive() -> void:
	if behind:  # a newer notice came first: wait behind it
		modulate = _behind_tint()
	else:
		Motion.show(self, Motion.Kind.DROP)


func _waiting() -> bool:
	return behind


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


func _gone() -> void:
	if self in _notices:
		_notices.erase(self)
		_restack_later()  # the rest move up
	super()


## In the free area's top lane (NoticeLane), fitted to the text, beside or
## under what sits there and under the newer notices.
func _place() -> void:
	var parent := get_parent_control()
	if parent == null or Motion.is_animating(self) and not _leaving and modulate.a > 0.0:
		return
	if behind:
		_place_behind()
		return
	var free := UiStack.free_area(parent.size)
	var m := Ui.dp(MARGIN)
	var lane := Rect2(free.position.x + m, free.position.y, maxf(free.size.x - 2.0 * m, 0.0), free.size.y)
	var w := minf(lane.size.x, Ui.dp(MAX_WIDTH))
	# Room under it for the edges of the ones behind.
	var peek := Ui.dp(PEEK) * float(maxi(notices().size() - 1, 0))
	var r := NoticeLane.place(lane, UiStack.notice_top if UiStack.notice_top >= 0.0 else free.position.y + Ui.dp(NOTICE_GAP),
		_lane_blockers(), minf(Ui.dp(MIN_NOTICE_WIDTH), w), minf(_natural_width(), w),
		func(at_w: float) -> float: return _height_at(at_w) + peek, Ui.dp(NOTICE_GAP))
	r.size.y -= peek
	# Compared with where it was put, not with `size`: a container can hold
	# its size at its minimum for a frame, and chasing that re-placed the
	# stack in a loop that flooded the message queue.
	var rect := Rect2(r.position.round(), r.size)
	var moved := not rect.is_equal_approx(_rest)
	_rest = rect
	size = rect.size
	position = rect.position
	if moved:  # the ones behind follow it (they only read _rest)
		for n in notices():
			if n.behind:
				n._place_behind()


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


## What a notice keeps clear of: the HUD's (UiStack.notice_blockers) and
## the newer notices, each across the whole lane so the older ones stack
## under it rather than beside it.
func _lane_blockers() -> Array[Rect2]:
	var out: Array[Rect2] = UiStack.notice_blockers.duplicate()
	for v: Variant in _notices:
		if not is_instance_valid(v):
			continue
		var n := v as Notice
		if n == self:
			break
		if n.is_open():
			out.append(Rect2(-LANE_WIDE * 0.5, n.position.y, LANE_WIDE, n.size.y))
	return out
