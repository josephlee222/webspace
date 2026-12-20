class_name BuildGestures
extends RefCounted
## Turns touches and mouse buttons over the build view into what they mean
## (0.4.0 M20.22, docs/building.md), so the view only forwards events and
## the rules stay testable without a screen:
##
## - Touch: a quick tap places (the current tool at that spot); a drag
##   turns; holding still for HOLD_MS, then dragging, paints a line of
##   blocks; two fingers pinch to zoom and move together to pan.
## - Mouse: a click places; dragging with the left button paints; the
##   middle button turns (with Shift, pans); the wheel zooms. The view
##   handles the right button (erase) and Alt+click (pick) itself.
##
## A press that is canceled never places (the ui-kit rule from 0.3.1): a
## second finger, a drag past the slop, or the system taking the touch.
## Positions are in the view's pixels; `slop` is in the same pixels.

signal tapped(at: Vector2)
signal turned(pixels: Vector2)
signal zoomed(steps: float)
signal panned(pixels: Vector2)
signal paint_started(at: Vector2)
signal painted(at: Vector2)
signal paint_ended

enum State { IDLE, PENDING, TURN, PAINT, TWO, DONE }

## Held this long without moving, a touch paints instead of turning.
const HOLD_MS := 280
## Pinch: this ratio of finger distance is one zoom step.
const PINCH_STEP := 1.15

## Moving farther than this (pixels) is a drag, not a tap.
var slop := 10.0
var state := State.IDLE

var _fingers := {}  # index -> Vector2
var _start := Vector2.ZERO
var _last := Vector2.ZERO
var _down_ms := 0
var _mouse := false  # the gesture is the mouse's left button
var _pinch := 0.0  # finger distance at the last zoom step
var _mid := Vector2.ZERO


## A finger went down or up.
func touch(index: int, at: Vector2, pressed: bool, now_ms: int) -> void:
	if pressed:
		_fingers[index] = at
		if _fingers.size() == 1:
			_begin(at, now_ms, false)
		elif _fingers.size() == 2:
			_cancel()
			state = State.TWO
			_pinch = _spread()
			_mid = _middle()
		return
	if not _fingers.has(index):
		return
	_fingers.erase(index)
	if _fingers.is_empty():
		_finish(at)
	elif state == State.TWO:
		state = State.DONE  # the rest of the fingers do nothing until all lift


## A finger moved.
func drag(index: int, at: Vector2, now_ms: int) -> void:
	if not _fingers.has(index):
		return
	_fingers[index] = at
	if state == State.TWO:
		if _fingers.size() < 2:
			return
		var spread := _spread()
		if _pinch > 0.0 and spread > 0.0:
			var steps := log(spread / _pinch) / log(PINCH_STEP)
			if absf(steps) >= 0.25:
				zoomed.emit(steps)
				_pinch = spread
		var mid := _middle()
		panned.emit(mid - _mid)
		_mid = mid
		return
	_move(at, now_ms)


## Time passed with no event: a still finger becomes a paint.
func update(now_ms: int) -> void:
	if state == State.PENDING and not _mouse and now_ms - _down_ms >= HOLD_MS:
		state = State.PAINT
		paint_started.emit(_start)


## The mouse's left button went down or up.
func mouse_left(at: Vector2, pressed: bool, now_ms: int) -> void:
	if pressed:
		_begin(at, now_ms, true)
	elif _mouse:
		_finish(at)


## The mouse moved with the left button held.
func mouse_drag(at: Vector2, now_ms: int) -> void:
	if _mouse:
		_move(at, now_ms)


## The middle button dragged: turns, or pans with Shift.
func mouse_middle(relative: Vector2, shift: bool) -> void:
	if shift:
		panned.emit(relative)
	else:
		turned.emit(relative)


## The system took the touch (a notification, the app going away), or the
## view closed: nothing that was pending places.
func cancel() -> void:
	_cancel()
	_fingers.clear()
	_mouse = false
	state = State.IDLE


func _begin(at: Vector2, now_ms: int, mouse: bool) -> void:
	state = State.PENDING
	_start = at
	_last = at
	_down_ms = now_ms
	_mouse = mouse


func _move(at: Vector2, now_ms: int) -> void:
	match state:
		State.PENDING:
			update(now_ms)
			if state == State.PAINT:
				painted.emit(at)
			elif at.distance_to(_start) > slop:
				if _mouse:
					state = State.PAINT  # the left button paints from where it went down
					paint_started.emit(_start)
					painted.emit(at)
				else:
					state = State.TURN
					turned.emit(at - _start)
		State.TURN:
			turned.emit(at - _last)
		State.PAINT:
			painted.emit(at)
	_last = at


func _finish(at: Vector2) -> void:
	match state:
		State.PENDING:
			tapped.emit(at)
		State.PAINT:
			paint_ended.emit()
	state = State.IDLE
	_mouse = false


## Stops what the first finger was doing: a pending tap is dropped, a paint
## ends where it got to (its blocks are already placed).
func _cancel() -> void:
	if state == State.PAINT:
		paint_ended.emit()
	state = State.IDLE


func _spread() -> float:
	var p: Array = _fingers.values()
	return (p[0] as Vector2).distance_to(p[1]) if p.size() >= 2 else 0.0


func _middle() -> Vector2:
	var p: Array = _fingers.values()
	return ((p[0] as Vector2) + (p[1] as Vector2)) * 0.5 if p.size() >= 2 else _last
