class_name CreatorPointer
extends RefCounted
## The editor's pointer rules, apart from CreatorScreen so they are testable:
## touches and the left button go to BuildGestures (tap, turn, pinch, pan,
## draw); the right button erases on a click and turns on a drag; the middle
## button pans (Shift turns); the wheel zooms towards the pointer; Alt+click
## takes a colour; moving with no button down shows the ghost cube where the
## tool would act.

var model: CreatorModel
var gestures: BuildGestures
## Pixels a press may move and still be a click.
var slop := 10.0
## The pointer's last position (viewport pixels), or (-1, -1).
var last := Vector2(-1, -1)
## The world view's height in pixels (panning moves by it).
var view_height := 720.0

var _right_from := Vector2(-1, -1)
var _right_turning := false
var _middle := false


func _init(m: CreatorModel, g: BuildGestures) -> void:
	model = m
	gestures = g


## Sends what the gestures make of the pointer to the tools and the camera.
func connect_tools() -> void:
	gestures.tapped.connect(model.tools.tap)
	gestures.turned.connect(model.turn)
	gestures.zoomed.connect(func(steps: float) -> void: model.zoom(steps, last))
	gestures.panned.connect(func(px: Vector2) -> void: model.pan(px, view_height))
	gestures.paint_started.connect(func(at: Vector2) -> void:
		Haptics.long_press()
		model.tools.begin(at))
	gestures.painted.connect(model.tools.drag)
	gestures.paint_ended.connect(model.tools.end)


## One event over the world; `xf` maps it to viewport pixels. True when it
## was a pointer event (the screen accepts it).
func handle(event: InputEvent, xf: Transform2D) -> bool:
	var now := Time.get_ticks_msec()
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		last = xf * t.position
		if t.canceled:
			gestures.cancel()
			model.tools.cancel()
		else:
			gestures.touch(t.index, last, t.pressed, now)
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		last = xf * d.position
		gestures.drag(d.index, last, now)
	elif event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION:
		_button(event as InputEventMouseButton, xf * event.position, now)
	elif event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
		_motion(event as InputEventMouseMotion, xf * event.position, now)
	else:
		return false
	return true


func _button(mb: InputEventMouseButton, at: Vector2, now: int) -> void:
	last = at
	match mb.button_index:
		MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.alt_pressed:
				model.tools.pick_at(at)
			else:
				gestures.mouse_left(at, mb.pressed, now)
		MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				_right_from = at
				_right_turning = false
			else:
				if not _right_turning and _right_from.x >= 0.0:
					model.tools.erase_at(at)
				_right_from = Vector2(-1, -1)
				_right_turning = false
		MOUSE_BUTTON_MIDDLE:
			_middle = mb.pressed
		MOUSE_BUTTON_WHEEL_UP:
			if mb.pressed:
				model.zoom(mb.factor if mb.factor > 0.0 else 1.0, at)
		MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				model.zoom(-(mb.factor if mb.factor > 0.0 else 1.0), at)


func _motion(mm: InputEventMouseMotion, at: Vector2, now: int) -> void:
	last = at
	if _right_from.x >= 0.0 and mm.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		if _right_turning or at.distance_to(_right_from) > slop:
			_right_turning = true
			model.turn(mm.relative)
		return
	if _middle:
		if mm.shift_pressed:
			model.turn(mm.relative)
		else:
			model.pan(mm.relative, view_height)
		return
	if mm.button_mask & MOUSE_BUTTON_MASK_LEFT:
		gestures.mouse_drag(at, now)
	else:
		model.tools.pointer_moved(at)
