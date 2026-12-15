class_name Respawner
extends Node
## Puts the avatar back at its spawn point when it falls too far
## (spec: falling 50 m below the lowest collider).

signal respawned

@export var avatar: AvatarController
@export var fall_limit := 50.0

var spawn := Transform3D.IDENTITY
## World Y below which the avatar is respawned.
var kill_y := -50.0


## Call after a space loads.
func configure(info: SpaceInfo, spawn_transform: Transform3D) -> void:
	spawn = spawn_transform
	kill_y = info.lowest_collider_y - fall_limit


func _physics_process(_delta: float) -> void:
	if avatar and avatar.global_position.y < kill_y:
		respawn()


func respawn() -> void:
	avatar.teleport(spawn)
	respawned.emit()
