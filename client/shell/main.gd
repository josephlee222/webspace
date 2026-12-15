extends Node3D
## Entry scene. Later milestones replace this with the browser shell (M2).


func _ready() -> void:
	var info := "3D Webspace · Godot %s · %s" % [
		Engine.get_version_info().string,
		RenderingServer.get_current_rendering_driver_name(),
	]
	$Status.text = info
	print(info)
