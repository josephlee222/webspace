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
}

## Effective setting: the user's choice, else the OS's.
var reduce_motion := false

var _tweens := {}  # node instance id -> Tween
var _rest := {}  # node instance id -> resting position


func _ready() -> void:
	refresh_reduce_motion()


## Re-reads Reduce motion (settings "on"/"off", else the OS setting).
func refresh_reduce_motion() -> void:
	var choice := UserSettings.reduce_motion()
	reduce_motion = choice == "on" if choice in ["on", "off"] else Platform.reduce_motion()


## Shows `node` with the `kind` animation over `duration` (default by kind)
## after `delay`. Ends visible, opaque, at scale 1 and its resting position.
func show(node: CanvasItem, kind := Kind.FADE, duration := -1.0, delay := 0.0) -> Tween:
	var id := node.get_instance_id()
	var was_hidden := not node.visible or not _tweens.has(id) and node.modulate.a < 0.01
	var rest := _rest_position(node)
	var tween := _restart(node)
	node.visible = true
	var t := _duration(kind, duration)
	if reduce_motion:
		kind = Kind.FADE
		t = REDUCED
	if was_hidden:
		node.modulate.a = 0.0
		_set_start(node, kind, rest)
	tween.set_parallel(true).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	if delay > 0.0:
		tween.tween_interval(delay)
		tween.chain()
	tween.tween_property(node, "modulate:a", 1.0, t)
	if node is Control or node is Node2D:
		tween.tween_property(node, "position", rest, t)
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
	var rest := _rest_position(node)
	var tween := _restart(node)
	var t := _duration(kind, duration) * EXIT_FACTOR
	if reduce_motion:
		kind = Kind.FADE
		t = REDUCED
	tween.set_parallel(true).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
	tween.tween_property(node, "modulate:a", 0.0, t)
	if node is Control or node is Node2D:
		var target := _offset_target(node, kind, rest)
		tween.tween_property(node, "position", target[0], t)
		tween.tween_property(node, "scale", target[1], t)
	tween.chain().tween_callback(func() -> void:
		node.visible = false
		node.modulate.a = 1.0
		if node is Control or node is Node2D:
			node.position = rest
			node.scale = Vector2.ONE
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
	var tween := _restart(node, false)
	tween.tween_property(node, "scale", Vector2(0.96, 0.96), FAST * 0.5).set_ease(Tween.EASE_OUT)
	tween.tween_property(node, "scale", Vector2.ONE, FAST * 0.5).set_ease(Tween.EASE_IN)
	tween.tween_callback(_finish.bind(node.get_instance_id()))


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


func _restart(node: CanvasItem, keep_rest := true) -> Tween:
	var id := node.get_instance_id()
	var old: Tween = _tweens.get(id)
	if old and old.is_valid():
		old.kill()
	if not keep_rest:
		_rest.erase(id)
	var tween := node.create_tween()
	_tweens[id] = tween
	return tween


## Where the node sits when not animating: remembered from the first call so
## an interrupted slide returns to the right place.
func _rest_position(node: CanvasItem) -> Vector2:
	if not (node is Control or node is Node2D):
		return Vector2.ZERO
	var id := node.get_instance_id()
	if not _rest.has(id):
		_rest[id] = node.position
	return _rest[id]


func _set_start(node: CanvasItem, kind: Kind, rest: Vector2) -> void:
	if not (node is Control or node is Node2D):
		return
	var target := _offset_target(node, kind, rest)
	node.position = target[0]
	node.scale = target[1]


## [position, scale] at the hidden end of `kind`.
func _offset_target(node: CanvasItem, kind: Kind, rest: Vector2) -> Array:
	var d := Ui.ui_scale
	match kind:
		Kind.RISE:
			return [rest + Vector2(0, 12 * d), Vector2.ONE]
		Kind.SLIDE_UP:
			return [rest + Vector2(0, 16 * d), Vector2.ONE]
		Kind.NUDGE:
			return [rest + Vector2(0, 8 * d), Vector2.ONE]
		Kind.DROP:
			return [rest - Vector2(0, 16 * d), Vector2.ONE]
		Kind.SHEET:
			var h: float = node.size.y if node is Control else 64.0 * d
			return [rest + Vector2(0, h), Vector2.ONE]
		Kind.POP:
			if node is Control:
				node.pivot_offset = node.size * 0.5
			return [rest, Vector2(0.96, 0.96)]
	return [rest, Vector2.ONE]


func _finish(id: int) -> void:
	_tweens.erase(id)
	_rest.erase(id)
