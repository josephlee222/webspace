class_name InteractModel
extends ScreenModel
## What the visitor can press right now (v0.2 M10.12, M10.13), for
## InteractHud: the interactable in reach, its prompt, and why pressing
## can't work when it can't ("Interactive parts need a connection"). It
## wraps SpaceLogic and the avatar so the view never touches them.
##
## The target is the nearest interactable in reach; with the mouse
## captured (desktop mouse look) it is the one nearest the middle of the
## view, so the centre dot picks between two buttons side by side.

## The visitor pressed (the view answers at once, before the room does).
signal pressed

## How far off the view's centre (degrees) a captured-mouse target may be.
const AIM_DEGREES := 30.0
## Taps this close (dp) to a thing's point on screen count as on it.
const TAP_DP := 40.0
## Drawn parts of one node checked for a tap.
const MAX_VISUALS := 16
## Seconds between looking for a target (walking speed is slow).
const EVERY := 0.1

var logic: SpaceLogic
var avatar: Node3D
## func() -> bool: the mouse is captured (MouseLook).
var captured: Callable = func() -> bool: return false
## func() -> Camera3D: the camera the world is seen through.
var camera: Callable = func() -> Camera3D: return null

## The interactable in reach ("" when none) and its prompt.
var target := ""
var prompt := ""
## Not "" when the room can't hear a press: say this instead.
var note := ""
## The space has logic and the visitor is in it.
var active := false
## The mouse is captured (show the centre dot).
var aiming := false

var _wait := 0.0


func attach(l: SpaceLogic, body: Node3D) -> void:
	logic = l
	avatar = body
	l.changed.connect(refresh)
	l.pressed.connect(func(_name: String) -> void: pressed.emit())


## Looks for a target every EVERY seconds.
func tick(delta: float) -> void:
	_wait -= delta
	if _wait <= 0.0:
		_wait = EVERY
		refresh()


func refresh() -> void:
	var was := [target, prompt, note, active, aiming]
	active = logic != null and logic.def != null and is_instance_valid(avatar) and avatar.is_inside_tree()
	aiming = active and bool(captured.call())
	target = _pick() if active else ""
	prompt = logic.prompt(target) if target != "" else ""
	note = logic.status_note() if target != "" else ""
	if was != [target, prompt, note, active, aiming]:
		notify_changed()


## Presses the target (E, the Interact button, a click with the mouse
## captured). False when there is none or the room can't hear it.
func press() -> bool:
	refresh()
	if target == "":
		return false
	return logic.interact(target)


## A tap or click on the world at `at` (viewport pixels): presses the
## interactable in reach drawn there. False when the tap hit none (the
## caller then does what a tap does otherwise).
func tap(at: Vector2, dp_scale: float) -> bool:
	var cam: Camera3D = camera.call()
	if not active or cam == null:
		return false
	var best := ""
	var best_d := INF
	for name in logic.in_reach(avatar.global_position):
		var d := _screen_distance(cam, name, at)
		if d < best_d:
			best_d = d
			best = name
	if best == "" or best_d > TAP_DP * dp_scale:
		return false
	target = best
	logic.interact(best)
	notify_changed()
	return true


## How far (pixels) `at` is from `name` on screen: 0 inside its nodes'
## outline, else the distance to its point.
func _screen_distance(cam: Camera3D, name: String, at: Vector2) -> float:
	for node in logic.nodes_of(name):
		for vi in _visuals(node):
			if vi.is_visible_in_tree() and _screen_rect(cam, vi.global_transform * vi.get_aabb()).has_point(at):
				return 0.0
	for box in logic.boxes_of(name):
		if _screen_rect(cam, box).has_point(at):
			return 0.0
	var p := logic.position_of(name)
	if cam.is_position_behind(p):
		return INF
	return cam.unproject_position(p).distance_to(at)


## The node itself when it draws, else what draws under it (a prop's
## node holds its mesh chunks), at most MAX_VISUALS of them.
static func _visuals(node: Node) -> Array[VisualInstance3D]:
	var out: Array[VisualInstance3D] = []
	if node is VisualInstance3D:
		out.append(node)
		return out
	for child in node.find_children("*", "VisualInstance3D", true, false):
		out.append(child)
		if out.size() >= MAX_VISUALS:
			break
	return out


static func _screen_rect(cam: Camera3D, box: AABB) -> Rect2:
	var rect := Rect2()
	var first := true
	for i in 8:
		var corner := box.get_endpoint(i)
		if cam.is_position_behind(corner):
			return Rect2()
		var s := cam.unproject_position(corner)
		rect = Rect2(s, Vector2.ZERO) if first else rect.expand(s)
		first = false
	return rect


func _pick() -> String:
	var near := logic.in_reach(avatar.global_position)
	if near.is_empty():
		return ""
	var cam: Camera3D = camera.call()
	if not aiming or cam == null:
		return near[0]
	var forward := -cam.global_transform.basis.z
	var best := ""
	var best_angle := deg_to_rad(AIM_DEGREES)
	for name in near:
		var to := logic.position_of(name) - cam.global_position
		var angle := forward.angle_to(to)
		if angle < best_angle:
			best_angle = angle
			best = name
	return best
