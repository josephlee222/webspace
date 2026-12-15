extends Node3D
## Entry scene for M1: loads one space from disk and drops the avatar in.
## M2 replaces this with the browser shell (address bar, navigation).
##
## Space path, first match wins:
##   1. command line: -- --space=/path/to/scene.glb
##   2. the repo's sample (running from a checkout): samples/plaza/scene.glb
##   3. bundled with the app: res://spaces/plaza/scene.glb
## Add -- --debug-overlay to start with the frame-time overlay shown (F3 or a
## three-finger tap toggles it).

const BUNDLED_SPACE := "res://spaces/plaza/scene.glb"
## Stands in for the manifest's "spawn" until M2 reads space.json.
const SPAWN_NAME := "lobby"

var avatar: AvatarController


func _ready() -> void:
	var overlay := DebugOverlay.new()
	add_child(overlay)
	if "--debug-overlay" in OS.get_cmdline_user_args():
		overlay.toggle()
	_status("3D Webspace · Godot %s · %s" % [
		Engine.get_version_info().string,
		RenderingServer.get_current_rendering_driver_name(),
	])
	var path := _space_path()
	if path.is_empty():
		_status("No space found. Run: python3 samples/plaza/generate.py")
		return
	var result: SpaceLoader.Result = await SpaceLoader.new().load_glb(path)
	if not result.ok():
		_status("Could not load %s: %s" % [path, result.message])
		return
	add_child(result.root)
	_spawn_avatar(result.root, SpaceInfo.from_scene(result.root))
	_status("%s · %d nodes · %.0f ms" % [path.get_file(), result.node_count, result.elapsed_ms])


func _spawn_avatar(_space: Node3D, info: SpaceInfo) -> void:
	avatar = AvatarController.new()
	avatar.name = "Avatar"
	add_child(avatar)
	var model := AvatarCatalog.scene(AvatarCatalog.DEFAULT)
	if model:
		avatar.set_model(model)
	var spawn := info.pick_spawn("", SPAWN_NAME)
	avatar.teleport(spawn)
	var respawner := Respawner.new()
	respawner.avatar = avatar
	respawner.configure(info, spawn)
	add_child(respawner)
	var touch := TouchControls.new()
	touch.move_input = avatar.input
	$HUD.add_child(touch)


func _space_path() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--space="):
			return arg.trim_prefix("--space=")
	var repo_sample := ProjectSettings.globalize_path("res://").path_join("../samples/plaza/scene.glb").simplify_path()
	if not OS.has_feature("template") and FileAccess.file_exists(repo_sample):
		return repo_sample
	if FileAccess.file_exists(BUNDLED_SPACE):
		return BUNDLED_SPACE
	return ""


func _status(text: String) -> void:
	$HUD/Status.text = text
	print(text)
