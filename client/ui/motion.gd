extends Node
## App animations (plan M6.15), registered as the `Motion` autoload.
##
## Panels, sheets, menus and cards call Motion.show / Motion.hide instead of
## setting `visible`, so every screen moves the same way and Reduce motion
## works everywhere. Tweens animate only modulate, scale and position, never
## size or anchors, so nothing re-lays out during an animation, and Motion
## itself runs no per-frame script.
##
## Things that appear ease out (cubic); things that leave ease in and run
## about a third shorter. A new call on a node interrupts its running
## animation. Nothing blocks input while it animates.

## Durations in seconds (motion spec).
const FAST := 0.12
const STANDARD := 0.2
const SLOW := 0.32
## Reduce motion: every kind becomes a fade this long.
const REDUCED := 0.1
## Leaving runs this fraction of the entering time.
const EXIT_FACTOR := 0.67

## How a node enters or leaves. Offsets are in dp.
enum Kind {
	FADE,  ## opacity only
	RISE,  ## fade + 12 dp up (start page cards)
	SLIDE_UP,  ## fade + 16 dp up (portal card)
	SHEET,  ## from the bottom edge, by its own height (bottom sheets)
	DROP,  ## fade + from 16 dp above (toasts)
	POP,  ## fade + scale from 96% around the pivot (menus, loading card)
	NUDGE,  ## fade + 8 dp up (chat lines)
	SIDE_LEFT,  ## from the left edge, by its own width (left side sheets)
	SIDE_RIGHT,  ## from the right edge, by its own width (right side sheets)
}

## Effective setting: the user's choice, else the OS's.
var reduce_motion := false

var _tweens := {}  # node instance id -> Tween
var _rest := {}  # node instance id -> resting position


func _ready() -> void:
	refresh_reduce_motion()  # the OS's until the app applies Settings > Reduce motion


## Applies Reduce motion: "on", "off", or "" to follow the OS setting.
func refresh_reduce_motion(choice := "") -> void:
	reduce_motion = choice == "on" if choice in ["on", "off"] else Platform.reduce_motion()


## Shows `node` with the `kind` animation over `duration` (default by kind)
## after `delay`. Ends visible, opaque, at scale 1 and its resting position.
func show(node: CanvasItem, kind := Kind.FADE, duration := -1.0, delay := 0.0) -> Tween:
	var id := node.get_instance_id()
	var was_hidden := not node.visible or not _tweens.has(id) and node.modulate.a < 0.01
	var t := _duration(kind, duration)
	if reduce_motion:
		kind = Kind.FADE
		t = REDUCED
	var move := _offset(node, kind)
	var slide := _slide_state(node, was_hidden)
	var tween := _restart(node)
	node.visible = true
	if was_hidden:
		node.modulate.a = 0.0
		node.scale = move[1]
		if move[0] != Vector2.ZERO and (slide.has("base") or slide.has("offsets")):
			_move(node, slide, move[0])
	tween.set_parallel(true).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	if delay > 0.0:
		tween.tween_interval(delay)
		tween.chain()
	tween.tween_property(node, "modulate:a", 1.0, t)
	if move[0] != Vector2.ZERO:
		tween.tween_method(_slide.bind(node, move[0], slide), _progress(node, move[0], slide), 1.0, t)
	if move[1] != Vector2.ONE or node.scale != Vector2.ONE:
		tween.tween_property(node, "scale", Vector2.ONE, t)
	tween.chain().tween_callback(_finish.bind(id))
	return tween


## Hides `node` with the reverse of `kind`. Ends invisible, with modulate,
## scale and position restored so the next show starts clean.
func hide(node: CanvasItem, kind := Kind.FADE, duration := -1.0) -> Tween:
	var id := node.get_instance_id()
	if not node.visible:
		_restart(node).kill()
		_finish(id)
		return null
	var t := _duration(kind, duration) * EXIT_FACTOR
	if reduce_motion:
		kind = Kind.FADE
		t = REDUCED
	var move := _offset(node, kind)
	var slide := _slide_state(node, false)
	var tween := _restart(node)
	tween.set_parallel(true).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
	tween.tween_property(node, "modulate:a", 0.0, t)
	if move[0] != Vector2.ZERO:
		tween.tween_method(_slide.bind(node, move[0], slide), _progress(node, move[0], slide), 0.0, t)
	if move[1] != Vector2.ONE:
		tween.tween_property(node, "scale", move[1], t)
	tween.chain().tween_callback(func() -> void:
		node.visible = false
		node.modulate.a = 1.0
		node.scale = Vector2.ONE
		_move(node, slide, Vector2.ZERO)
		_finish(id))
	return tween


## Fades `from` out while `to` fades in, in the same place (toolbar
## address when switching tabs).
func crossfade(from: CanvasItem, to: CanvasItem, duration := FAST) -> void:
	if from and from != to:
		hide(from, Kind.FADE, duration / EXIT_FACTOR)
	if to:
		show(to, Kind.FADE, duration)


## Button press: scales to 96% and back.
func press(node: Control) -> void:
	if reduce_motion:
		return
	node.pivot_offset = node.size * 0.5
	var tween := _restart(node)
	tween.tween_property(node, "scale", Vector2(0.96, 0.96), FAST * 0.5).set_ease(Tween.EASE_OUT)
	tween.tween_property(node, "scale", Vector2.ONE, FAST * 0.5).set_ease(Tween.EASE_IN)
	tween.tween_callback(_finish.bind(node.get_instance_id()))


## `node` was placed again while it may be sliding (a sheet fitted to
## content that grew): a running slide goes on to the new resting offsets
## instead of putting the old ones back.
func moved_rest(node: Control) -> void:
	var st: Dictionary = _rest.get(node.get_instance_id(), {})
	if st.has("offsets"):
		st.offsets = Vector4(node.offset_left, node.offset_top, node.offset_right, node.offset_bottom)


## True while `node` has a Motion animation running.
func is_animating(node: CanvasItem) -> bool:
	var tween: Tween = _tweens.get(node.get_instance_id())
	return tween != null and tween.is_valid() and tween.is_running()


## Snaps every running animation of `node` to its end state.
func finish_now(node: CanvasItem) -> void:
	var tween: Tween = _tweens.get(node.get_instance_id())
	if tween and tween.is_valid():
		tween.custom_step(10.0)


func _duration(kind: Kind, duration: float) -> float:
	if duration >= 0.0:
		return duration
	match kind:
		Kind.POP, Kind.NUDGE:
			return FAST
		_:
			return STANDARD


func _restart(node: CanvasItem) -> Tween:
	var id := node.get_instance_id()
	var old: Tween = _tweens.get(id)
	if old and old.is_valid():
		old.kill()
	var tween := node.create_tween()
	_tweens[id] = tween
	return tween


## Slide state shared by a node's show and hide: "base" is its resting
## position. A container child that was hidden has no trustworthy position
## until its container sorts, so its base is read on the first step.
func _slide_state(node: CanvasItem, was_hidden: bool) -> Dictionary:
	var id := node.get_instance_id()
	if _rest.has(id):
		return _rest[id]  # an animation is running: keep its resting place
	var st := {}
	if not (was_hidden and node.get_parent() is Container) and (node is Control or node is Node2D):
		st.base = node.position
	if _moves_by_offsets(node):
		var c := node as Control
		st.offsets = Vector4(c.offset_left, c.offset_top, c.offset_right, c.offset_bottom)
	_rest[id] = st
	return st


## A Control its container doesn't place slides by shifting its four
## offsets. Writing `position` would bake its size at that moment into the
## offsets: a size grown for a frame by a passing tall minimum (a wrapping
## label measured before it had a width) then stayed, and the history sheet
## ended taller than the screen with Clear all history cut off.
static func _moves_by_offsets(node: CanvasItem) -> bool:
	return node is Control and not (node.get_parent() is Container)


func _slide(p: float, node: CanvasItem, offset: Vector2, st: Dictionary) -> void:
	if not is_instance_valid(node):
		return
	_move(node, st, offset * (1.0 - p))


## Puts `node` `shift` away from its resting place.
func _move(node: CanvasItem, st: Dictionary, shift: Vector2) -> void:
	if st.has("offsets"):
		var o: Vector4 = st.offsets
		var c := node as Control
		c.offset_left = o.x + shift.x
		c.offset_top = o.y + shift.y
		c.offset_right = o.z + shift.x
		c.offset_bottom = o.w + shift.y
		return
	if not st.has("base"):
		if shift == Vector2.ZERO:
			return  # never moved: nothing to put back
		st.base = node.position
	node.position = st.base + shift


## How far along a slide the node is now (1 = at rest), so an interrupted
## animation continues from where it is.
func _progress(node: CanvasItem, offset: Vector2, st: Dictionary) -> float:
	if not st.has("base") or not node.visible:
		return 0.0
	var base: Vector2 = st.base
	var along: float = (node.position - base).dot(offset) / offset.length_squared()
	return clampf(1.0 - along, 0.0, 1.0)


## [position offset, scale] at the hidden end of `kind`.
func _offset(node: CanvasItem, kind: Kind) -> Array:
	if not (node is Control or node is Node2D):
		return [Vector2.ZERO, Vector2.ONE]
	var d := Ui.ui_scale
	match kind:
		Kind.RISE:
			return [Vector2(0, 12 * d), Vector2.ONE]
		Kind.SLIDE_UP:
			return [Vector2(0, 16 * d), Vector2.ONE]
		Kind.NUDGE:
			return [Vector2(0, 8 * d), Vector2.ONE]
		Kind.DROP:
			return [Vector2(0, -16 * d), Vector2.ONE]
		Kind.SHEET:
			var h: float = node.size.y if node is Control and node.size.y > 0.0 else 64.0 * d
			return [Vector2(0, h), Vector2.ONE]
		Kind.SIDE_LEFT, Kind.SIDE_RIGHT:
			var w: float = node.size.x if node is Control and node.size.x > 0.0 else 64.0 * d
			return [Vector2(-w if kind == Kind.SIDE_LEFT else w, 0), Vector2.ONE]
		Kind.POP:
			if node is Control:
				node.pivot_offset = node.size * 0.5
			return [Vector2.ZERO, Vector2(0.96, 0.96)]
	return [Vector2.ZERO, Vector2.ONE]


func _finish(id: int) -> void:
	_tweens.erase(id)
	_rest.erase(id)
