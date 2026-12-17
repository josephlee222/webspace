class_name AvatarSprings
extends Node
## Turns an avatar's spring bones (hair, skirts, tails: VRM spring chains)
## on only where they are worth their cost (v0.2 M9.4): on Medium and High
## quality, within RANGE_M of the camera. Elsewhere the bones rest.
##
## AvatarBuilder adds one to each imported avatar that has spring chains.

const RANGE_M := 15.0
const CHECK_S := 0.25

## Off on Low quality (the app sets it from QualityManager's tier).
static var allowed := true

var _simulators: Array[SpringBoneSimulator3D] = []
var _wait := 0.0


func _ready() -> void:
	for n in get_parent().find_children("*", "SpringBoneSimulator3D", true, false):
		_simulators.append(n as SpringBoneSimulator3D)
	_update()


func _process(delta: float) -> void:
	_wait -= delta
	if _wait <= 0.0:
		_wait = CHECK_S
		_update()


## Whether the springs move now.
func is_active() -> bool:
	return not _simulators.is_empty() and _simulators[0].active


func _update() -> void:
	var on := allowed
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var owner_3d := get_parent() as Node3D
	if on and cam and owner_3d:
		on = cam.global_position.distance_to(owner_3d.global_position) <= RANGE_M
	for s in _simulators:
		if s.active != on:
			s.active = on
			if on:
				s.reset()  # don't swing from where the bones were when it stopped
