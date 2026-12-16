extends Node3D
## Entry scene: the browser shell around one SpaceRuntime and the avatar.
##
## Start-up address, first match wins:
##   1. command line: -- --url=<address>, or a webspace:// link (DeepLinks)
##   2. command line: -- --space=/path/to/scene.glb  (a local file)
##   3. the repo's sample (running from a checkout): samples/plaza/scene.glb
##   4. bundled with the app: res://spaces/plaza/scene.glb
## Add -- --debug-overlay to start with the frame-time overlay shown (F3 or a
## three-finger tap toggles it).

const BUNDLED_SPACE := "res://spaces/plaza/scene.glb"
## Spawn for local files, which have no manifest.
const HOME_SPAWN := "lobby"

var runtime: SpaceRuntime
var shell: BrowserShell
var avatar: AvatarController
var respawner: Respawner


func _ready() -> void:
	var overlay := DebugOverlay.new()
	add_child(overlay)
	if "--debug-overlay" in OS.get_cmdline_user_args():
		overlay.toggle()
	_status("3D Webspace · Godot %s · %s" % [
		Engine.get_version_info().string,
		RenderingServer.get_current_rendering_driver_name(),
	])

	runtime = SpaceRuntime.new()
	runtime.name = "SpaceRuntime"
	add_child(runtime)
	runtime.loaded.connect(_on_space_loaded)
	runtime.teleport_requested.connect(func(xf: Transform3D) -> void: avatar.teleport(xf))
	runtime.failed.connect(func(kind: String, msg: String, url: String) -> void:
		_status("%s: %s (%s)" % [url, msg, kind]))

	shell = BrowserShell.new()
	shell.name = "Shell"
	shell.runtime = runtime
	$HUD.add_child(shell)

	_spawn_avatar()
	shell.typing_changed.connect(func(typing: bool) -> void: avatar.input.suspended = typing)

	var links := DeepLinks.new()
	links.name = "DeepLinks"
	add_child(links)
	links.opened.connect(_open_address)

	var url := _arg("--url=")
	if url == "":
		url = links.launch_link
	if url != "":
		_open_address(url)
		return
	var path := _local_space_path()
	if path.is_empty():
		_status("No space found. Type an address, or run: python3 samples/plaza/generate.py")
		return
	runtime.open_file(path, "Plaza")


func _spawn_avatar() -> void:
	avatar = AvatarController.new()
	avatar.name = "Avatar"
	avatar.process_mode = Node.PROCESS_MODE_DISABLED  # until a space is in
	add_child(avatar)
	var model := AvatarCatalog.scene(AvatarCatalog.DEFAULT)
	if model:
		avatar.set_model(model)
	respawner = Respawner.new()
	respawner.avatar = avatar
	add_child(respawner)
	var touch := TouchControls.new()
	touch.move_input = avatar.input
	$HUD.add_child(touch)


func _on_space_loaded(url: String, manifest: Dictionary, _root: Node3D, spawn: Transform3D, info: SpaceInfo) -> void:
	if url == "":  # a local file: no manifest spawn, use the home default
		spawn = info.pick_spawn("", HOME_SPAWN)
	avatar.set_gravity(absf(float(manifest.get("gravity", -9.81))))
	avatar.teleport(spawn)
	avatar.process_mode = Node.PROCESS_MODE_INHERIT
	respawner.configure(info, spawn)
	_status("%s · %s" % [manifest.get("title", ""), url if url != "" else "local file"])


func _open_address(url: String) -> void:
	shell.show_address(url)
	runtime.open(url)


func _arg(prefix: String) -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	# A deep link arrives as a plain argument on desktop (registered handler).
	if prefix == "--url=":
		for arg in OS.get_cmdline_args():
			if DeepLinks.is_deep_link(arg):
				return arg
	return ""


func _local_space_path() -> String:
	var path := _arg("--space=")
	if path != "":
		return path
	var repo_sample := ProjectSettings.globalize_path("res://").path_join("../samples/plaza/scene.glb").simplify_path()
	if not OS.has_feature("template") and FileAccess.file_exists(repo_sample):
		return repo_sample
	if FileAccess.file_exists(BUNDLED_SPACE):
		return BUNDLED_SPACE
	return ""


func _status(text: String) -> void:
	$HUD/Status.text = text
	print(text)
