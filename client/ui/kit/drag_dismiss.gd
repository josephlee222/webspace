class_name DragDismiss
extends RefCounted
## Drag to dismiss: a bottom sheet follows the finger down, a side sheet and a
## snackbar sideways, and they close when let go past CLOSE_FRACTION of their
## size or on a fling; otherwise they spring back. Back and the close button
## still work as before.
##
## TouchScroller starts the gesture: a finger that moves past the slop on a
## node with drag_close_direction() (and, inside a list, only once that
## list is at its top) drives it through drag_moved() and drag_released().
## Sheet and Snackbar implement those three with the helpers below.

## Let go past this fraction of the size along the drag: it closes.
const CLOSE_FRACTION := 0.3
## A release at least this fast (dp/s) towards closing closes too.
const FLING_DP := 600.0
## Dragged the wrong way, a sheet gives this fraction of the finger's path.
const RESIST := 0.15
## Fastest and slowest a let-go slide-out takes (s).
const OUT_MIN := 0.08
const OUT_MAX := 0.2


## The node's size along `dir` (px).
static func extent(node: Control, dir: Vector2) -> float:
	return node.size.y if absf(dir.y) > 0.5 else node.size.x


## Moves `node` with the finger: `shift` is how far it has moved since the
## gesture began (px). One-way drags resist the wrong way. Returns the
## distance along `dir` it is now.
static func follow(node: Control, dir: Vector2, shift: Vector2, both_ways := false) -> float:
	var along := shift.dot(dir)
	if along < 0.0 and not both_ways:
		along *= RESIST
	Motion.drag(node, dir * along)
	return along


## The finger let go of a panel that closes one way (Sheet, Overlay): springs
## it back, or slides it out and calls `close` with the slide (Tween, null
## without motion) for the panel's own closing to use.
static func let_go(node: Control, dir: Vector2, shift: Vector2, velocity: Vector2, close: Callable) -> void:
	if dir == Vector2.ZERO:
		return  # it is closing already
	var along := shift.dot(dir)
	var speed := velocity.dot(dir)
	var closing := closes(node, dir, along, speed)
	var tween := release(node, dir, along, speed, closing)
	if closing:
		close.call(tween)


## True when a release at `along` px with `speed` px/s (along `dir`)
## closes it.
static func closes(node: Control, dir: Vector2, along: float, speed: float, both_ways := false) -> bool:
	var size := extent(node, dir)
	if both_ways:
		along = absf(along)
		speed = absf(speed)
	return along > size * CLOSE_FRACTION or speed > Ui.dp(FLING_DP) and along > 0.0


## Lets go: slides out the rest of the way (at least as fast as the finger
## went) when it closes, else springs back. `sign` picks the side for a
## both-ways drag. Returns the tween.
static func release(node: Control, dir: Vector2, along: float, speed: float, close: bool) -> Tween:
	var side := dir * (signf(along) if along != 0.0 else 1.0)
	var full := side * extent(node, dir)
	if not close:
		return Motion.settle(node, full)
	var left := maxf(extent(node, dir) - absf(along), 0.0)
	var t := clampf(left / maxf(absf(speed), 1.0), OUT_MIN, OUT_MAX)
	return Motion.hide_to(node, full, t)
