class_name TouchControls
extends Control
## On-screen controls for phones and tablets (spec: Controls, Mobile).
##
## - Left half: a floating move stick. It appears where the finger lands.
## - Right half: drag to look; two fingers pinch to zoom.
## - Jump is a RoundButton in the HUD's thumb cluster (HudLayout), which
##   takes any finger, so jumping works while the stick is held.
##
## Every finger is tracked by its index, so moving, looking and jumping work
## at the same time. A finger that lands on a button or panel (any visible
## Control that stops mouse input, such as the address bar or the chat
## button) is left to that control. The node feeds a MoveInput; it holds no game logic.
## It hides itself on devices without a touchscreen unless `always_show`.

@export var move_input: MoveInput:
	set(v):
		if move_input and move_input.suspended_changed.is_connected(_on_suspended):
			move_input.suspended_changed.disconnect(_on_suspended)
		move_input = v
		if v:
			v.suspended_changed.connect(_on_suspended)
## Stick radius in pixels at 1x UI scale; full deflection at this distance.
@export var stick_radius := 90.0
## Look speed for drags, radians per pixel.
@export var look_sensitivity := 0.005
## Pinch distance change, in pixels, that counts as one zoom step.
@export var pinch_step_px := 60.0
@export var always_show := false

## The stick was used for the first time (the HUD hides its hint).
signal stick_used
## A short touch that hardly moved, on either side (tapping a thing in the
## world to interact with it, v0.2 M10.12). Position in viewport pixels.
signal tapped(position: Vector2)

const _NO_FINGER := -1
## Touches that start this close to the left edge are left to Android's
## Back swipe, not the stick (review U1).
const EDGE_DP := 24.0
## Height of the left-edge band where the Back swipe is turned off (Android
## allows 200 dp per edge), above the bottom gesture bar.
const EXCLUSION_DP := 200.0
## A tap: lifted within TAP_SECONDS, having moved less than TAP_DP.
const TAP_SECONDS := 0.3
const TAP_DP := 12.0

var _stick_finger := _NO_FINGER
var _stick_origin := Vector2.ZERO
var _stick_pos := Vector2.ZERO
var _look_fingers := {}  # index -> last position
var _taps := {}  # index -> [start position, start ms] while it may still be a tap
var _pinch_dist := 0.0
var _stick_used := false
var _was_running := false
## Controls looked at by the last hit test, for tests.
var hit_test_visits := 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE  # never steal mouse clicks on desktop
	visible = always_show or has_touch()
	visibility_changed.connect(_on_visibility_changed)
	resized.connect(_update_exclusion)


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED]:
		release_all()


## Lets go of every finger: the stick stops and looking ends. Called when the
## controls hide, the app pauses or loses focus, and typing starts, because
## the finger's lift may never reach us then (review B1).
func release_all() -> void:
	var had := _stick_finger != _NO_FINGER or not _look_fingers.is_empty()
	_stick_finger = _NO_FINGER
	_look_fingers.clear()
	_taps.clear()
	_pinch_dist = 0.0
	_was_running = false
	if move_input:
		move_input.release_touch()
	if had:
		queue_redraw()


func _on_suspended(on: bool) -> void:
	if on:
		release_all()


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		release_all()
	_update_exclusion()


## The left-edge band in screen pixels where Back swipes are off while the
## stick is usable.
func exclusion_rects() -> Array[Rect2i]:
	var out: Array[Rect2i] = []
	if not is_visible_in_tree() or size.y <= 0.0:
		return out
	var h := get_viewport_rect().size.y
	var band := Rect2(0.0, maxf(h - Ui.dp(EXCLUSION_DP + 48.0), 0.0), Ui.dp(48.0), Ui.dp(EXCLUSION_DP))
	var px := Ui._canvas_scale()
	out.append(Rect2i(Vector2i(band.position * px), Vector2i(band.size * px)))
	return out


func _update_exclusion() -> void:
	Platform.set_gesture_exclusion(exclusion_rects())


## A touchscreen is present (phones, tablets, touch laptops).
static func has_touch() -> bool:
	return DisplayServer.is_touchscreen_available()


## Current stick vector (x right, y down/back), length at most 1.
func stick_vector() -> Vector2:
	if _stick_finger == _NO_FINGER:
		return Vector2.ZERO
	return ((_stick_pos - _stick_origin) / stick_radius).limit_length(1.0)


func _input(event: InputEvent) -> void:
	if visible and handle_touch(event):
		get_viewport().set_input_as_handled()


## Handles one touch event. Public so tests can drive it. Returns true if used.
func handle_touch(event: InputEvent) -> bool:
	if event is InputEventScreenTouch:
		return _on_touch(event)
	if event is InputEventScreenDrag:
		return _on_drag(event)
	return false


func _on_touch(e: InputEventScreenTouch) -> bool:
	if e.pressed:
		if _gui_at(e.position):
			return false  # a button or panel under the finger gets it
		if e.position.x < Ui.dp(EDGE_DP):
			return false  # the system Back swipe starts here
		_taps[e.index] = [e.position, Time.get_ticks_msec()]
		if e.position.x < size.x * 0.5 and _stick_finger == _NO_FINGER:
			_stick_finger = e.index
			_stick_origin = e.position
			_stick_pos = e.position
			_push_move()
			if not _stick_used:
				_stick_used = true
				stick_used.emit()
		else:
			_look_fingers[e.index] = e.position
			_pinch_dist = _current_pinch()
		queue_redraw()
		return true
	# released
	_check_tap(e)
	if e.index == _stick_finger:
		_stick_finger = _NO_FINGER
		_push_move()
		queue_redraw()
		return true
	if _look_fingers.erase(e.index):
		_pinch_dist = _current_pinch()
		return true
	return false


func _check_tap(e: InputEventScreenTouch) -> void:
	var t: Variant = _taps.get(e.index)
	_taps.erase(e.index)
	if t == null or e.canceled:
		return  # a finger the system took (a Back swipe) is no tap
	var quick: bool = Time.get_ticks_msec() - int(t[1]) <= int(TAP_SECONDS * 1000.0)
	if quick and (e.position - (t[0] as Vector2)).length() < Ui.dp(TAP_DP):
		tapped.emit(e.position)


func _on_drag(e: InputEventScreenDrag) -> bool:
	if _taps.has(e.index) and (e.position - (_taps[e.index][0] as Vector2)).length() >= Ui.dp(TAP_DP):
		_taps.erase(e.index)
	if e.index == _stick_finger:
		_stick_pos = e.position
		# Drag the origin along when the finger goes past the rim, so the
		# stick never "sticks" at the edge.
		var off := _stick_pos - _stick_origin
		if off.length() > stick_radius:
			_stick_origin = _stick_pos - off.normalized() * stick_radius
		_push_move()
		queue_redraw()
		return true
	if not _look_fingers.has(e.index):
		return false
	var prev: Vector2 = _look_fingers[e.index]
	_look_fingers[e.index] = e.position
	if _look_fingers.size() >= 2:
		var d := _current_pinch()
		if _pinch_dist > 0.0 and move_input:
			var steps := (d - _pinch_dist) / pinch_step_px
			if absf(steps) >= 1.0:
				move_input.add_zoom(steps)
				_pinch_dist = d
		else:
			_pinch_dist = d
	elif move_input:
		move_input.add_look((e.position - prev) * look_sensitivity)
	return true


## True when a visible Control that takes taps covers `pos`. Godot feeds
## touches to this node before the GUI sees the emulated mouse click, so
## without this check the stick would swallow taps on buttons. Runs only
## when a finger goes down, and walks only what is on screen: hidden
## subtrees (start page, settings, closed sheets) and clipped containers
## the finger is outside of are skipped whole (Android review P5).
##
## Dialogs, menus, pages and snackbars live in UiStack's own layers above
## the HUD, so those are looked in too, topmost first (a dialog's buttons
## did nothing on phones while the stick took their taps).
func _gui_at(pos: Vector2) -> bool:
	hit_test_visits = 0
	var stack := get_tree().root.get_node_or_null(^"UiStack") if is_inside_tree() else null
	if stack:
		for i in range(stack.get_child_count() - 1, -1, -1):
			var layer := stack.get_child(i) as CanvasLayer
			if layer and layer.visible and _hit(layer, pos):
				return true
	# Our own UI layer (the HUD), or our parent when not under one.
	var scope: Node = get_parent()
	var up: Node = scope
	while up:
		if up is CanvasLayer:
			scope = up
			break
		up = up.get_parent()
	return _hit(scope, pos)


func _hit(node: Node, pos: Vector2) -> bool:
	for i in range(node.get_child_count() - 1, -1, -1):  # topmost first
		var child := node.get_child(i)
		if child == self:
			continue
		if child is CanvasLayer and not (child as CanvasLayer).visible:
			continue
		var c := child as Control
		if c:
			hit_test_visits += 1
			if not c.visible:
				continue
			var inside := c.get_global_rect().has_point(pos)
			if c.clip_contents and not inside:
				continue  # nothing inside can show outside its rect
			if not inside and c.has_method(&"touch_pad"):
				inside = Ui.touch_rect(c).has_point(pos)  # drawn small, hit at 48 dp
			if inside and c.mouse_filter == Control.MOUSE_FILTER_STOP and not c.is_ancestor_of(self):
				return true
		elif child is CanvasItem and not (child as CanvasItem).visible:
			continue
		if _hit(child, pos):
			return true
	return false


func _current_pinch() -> float:
	if _look_fingers.size() < 2:
		return 0.0
	var pts: Array = _look_fingers.values()
	return (pts[0] as Vector2).distance_to(pts[1])


func _push_move() -> void:
	if move_input:
		move_input.set_touch_move(stick_vector())
	var run := is_running()
	if run != _was_running:
		_was_running = run
		queue_redraw()


## The stick is pushed far enough to run (MoveInput.run_threshold).
func is_running() -> bool:
	return move_input != null and _stick_finger != _NO_FINGER and stick_vector().length() > move_input.run_threshold


## The rim colour: white while walking, the accent while running.
func rim_color() -> Color:
	return Ui.color(&"accent") if is_running() else Color(1, 1, 1, 0.5)


func _draw() -> void:
	if _stick_finger == _NO_FINGER:
		return
	draw_circle(_stick_origin, stick_radius, Color(1, 1, 1, 0.15))
	# The rim turns the accent colour and thickens while running (review U4).
	if is_running():
		draw_arc(_stick_origin, stick_radius, 0, TAU, 48, rim_color(), Ui.dp(4.0), true)
	else:
		draw_arc(_stick_origin, stick_radius, 0, TAU, 48, rim_color(), 2.0, true)
	draw_circle(_stick_origin + stick_vector() * stick_radius, stick_radius * 0.4, Color(1, 1, 1, 0.6))
