class_name TouchScroller
extends Node
## Drag to scroll on touch screens (Android feedback, S4). A finger that
## lands on a row, button, switch or slider inside a ScrollContainer and
## moves more than SLOP_DP, mostly along an axis the container scrolls,
## scrolls it (with a fling on release), and the control under the finger
## is let go without acting: no switch flipped, no button pressed. Godot's
## own ScrollContainer only drags from the gaps between controls.
##
## One instance, made by UiStack, serves every ScrollContainer in the app.
## A control that changes on touch-down (a slider jumping to the finger)
## puts itself back in cancel_touch(), which runs on the touched control and
## its parents up to the container.

## How far a finger moves before a tap becomes a scroll (Android's slop).
const SLOP_DP := 10.0
## Fling: slowest release speed that flings (dp/s), and how fast the fling
## slows (per second; 4 stops it in about a second).
const FLING_MIN_DP := 150.0
const FLING_DECAY := 4.0
## Turns the container's own drag off once this node scrolls it, so the two
## never move the same list.
const NO_NATIVE_DRAG := 1 << 20

var _index := -1  # the finger being watched, or -1
var _from := Vector2.ZERO  # where it landed (viewport)
var _scroll: ScrollContainer  # the container being scrolled, or null
var _vertical := true
var _anchor := Vector2.ZERO  # finger at take-over (viewport)
var _origin := Vector2.ZERO  # scroll offsets at take-over
var _velocity := 0.0  # along the axis, local px/s
var _last := 0.0  # last offset along the axis
var _last_usec := 0
var _fling: ScrollContainer
var _fling_v := 0.0
var _fling_at := 0.0
var _injecting := false


func _ready() -> void:
	name = "TouchScroller"
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)


## True while a finger scrolls a container.
func is_scrolling() -> bool:
	return _scroll != null


func _input(event: InputEvent) -> void:
	if _injecting:
		return
	var st := event as InputEventScreenTouch
	if st:
		_on_touch(st)
		return
	var drag := event as InputEventScreenDrag
	if drag:
		if drag.index != _index:
			return
		if _scroll == null and not _take(drag.position):
			return
		_follow(drag)
		get_viewport().set_input_as_handled()
		return
	# The mouse events emulated from the finger that scrolls.
	if _scroll and event.device == InputEvent.DEVICE_ID_EMULATION:
		if event is InputEventMouseMotion or event is InputEventMouseButton:
			get_viewport().set_input_as_handled()


func _on_touch(st: InputEventScreenTouch) -> void:
	if st.pressed:
		_stop_fling()
		if _index == -1:
			_index = st.index
			_from = st.position
		return
	if st.index != _index:
		return
	_index = -1
	if _scroll:
		var was := _scroll
		_scroll = null
		get_viewport().set_input_as_handled()  # not a tap on what is under it
		_start_fling(was)


## Takes the gesture when it moved past the slop along an axis that a
## container under the finger can scroll.
func _take(at: Vector2) -> bool:
	var moved := at - _from
	if moved.length() < Ui.dp(SLOP_DP):
		return false
	var hit := get_viewport().gui_get_hovered_control()
	_vertical = absf(moved.y) >= absf(moved.x)
	var sc := scrollable(hit, _vertical)
	if sc == null:
		_index = -1  # not a scroll: leave this finger to the controls
		return false
	_scroll = sc
	_anchor = at
	_origin = Vector2(sc.scroll_horizontal, sc.scroll_vertical)
	_velocity = 0.0
	_last = _origin.y if _vertical else _origin.x
	_last_usec = Time.get_ticks_usec()
	sc.scroll_deadzone = NO_NATIVE_DRAG
	_cancel_press(hit, sc)
	return true


## The nearest container around `c` that can scroll along the axis.
static func scrollable(c: Node, vertical: bool) -> ScrollContainer:
	while c:
		var sc := c as ScrollContainer
		if sc and sc.is_visible_in_tree():
			var mode := sc.vertical_scroll_mode if vertical else sc.horizontal_scroll_mode
			var bar: ScrollBar = sc.get_v_scroll_bar() if vertical else sc.get_h_scroll_bar()
			if mode != ScrollContainer.SCROLL_MODE_DISABLED and bar.max_value > bar.page + 0.5:
				return sc
		c = c.get_parent()
	return null


func _follow(drag: InputEventScreenDrag) -> void:
	var moved := (drag.position - _anchor) / _scroll.get_global_transform_with_canvas().get_scale()
	var offset := (_origin.y - moved.y) if _vertical else (_origin.x - moved.x)
	if _vertical:
		_scroll.scroll_vertical = roundi(offset)
	else:
		_scroll.scroll_horizontal = roundi(offset)
	# Speed from the finger's own path (events carry none on some devices).
	var now := Time.get_ticks_usec()
	var dt := maxf((now - _last_usec) / 1000000.0, 0.001)
	_velocity = lerpf(_velocity, (offset - _last) / dt, 0.6)
	_last = offset
	_last_usec = now


## Lets go of the control the finger pressed without it acting: the mouse
## leaves it and comes up elsewhere, as when a finger slides off a button.
## Straight up from the press, so a row's sideways swipe does not start.
func _cancel_press(hit: Control, sc: ScrollContainer) -> void:
	var n: Node = hit
	while n and n != sc:
		if n.has_method(&"cancel_touch"):
			n.cancel_touch()
		n = n.get_parent()
	# Text fields would select up to the far point and sliders follow it:
	# they come up where they went down (neither acts on release).
	var in_place := hit is LineEdit or hit is TextEdit or hit is Range
	var away := _from if in_place else Vector2(_from.x, -100000.0)
	_injecting = true
	if not in_place:
		var mm := InputEventMouseMotion.new()
		mm.device = InputEvent.DEVICE_ID_EMULATION
		mm.position = away
		mm.global_position = away
		mm.button_mask = MOUSE_BUTTON_MASK_LEFT
		get_viewport().push_input(mm, true)
	var up := InputEventMouseButton.new()
	up.device = InputEvent.DEVICE_ID_EMULATION
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = away
	up.global_position = away
	get_viewport().push_input(up, true)
	# The GUI lets go of the finger too, so its next drags go nowhere old.
	var lift := InputEventScreenTouch.new()
	lift.index = _index
	lift.position = away
	lift.pressed = false
	lift.canceled = true
	get_viewport().push_input(lift, true)
	_injecting = false


func _start_fling(sc: ScrollContainer) -> void:
	if absf(_velocity) < Ui.dp(FLING_MIN_DP) or not is_instance_valid(sc):
		return
	_fling = sc
	_fling_v = _velocity
	_fling_at = float(sc.scroll_vertical if _vertical else sc.scroll_horizontal)
	set_process(true)


## Stops a fling (a new touch does this by itself).
func stop() -> void:
	_stop_fling()


func _stop_fling() -> void:
	_fling = null
	set_process(false)


func _process(delta: float) -> void:
	if not is_instance_valid(_fling) or not _fling.is_visible_in_tree():
		_stop_fling()
		return
	_fling_at += _fling_v * delta
	_fling_v *= exp(-FLING_DECAY * delta)
	var before := _fling.scroll_vertical if _vertical else _fling.scroll_horizontal
	if _vertical:
		_fling.scroll_vertical = roundi(_fling_at)
	else:
		_fling.scroll_horizontal = roundi(_fling_at)
	var after := _fling.scroll_vertical if _vertical else _fling.scroll_horizontal
	# Stops when slow, or at an end (the container clamps the offset).
	if absf(_fling_v) < Ui.dp(SLOP_DP) or (after == before and absf(_fling_at - after) > 1.0):
		_stop_fling()
