extends Node3D
## Entry scene: the browser shell around one SpaceRuntime and the avatar.
##
## At start-up, first match wins:
##   1. command line: -- --url=<address>, or a webspace:// link (DeepLinks)
##   2. command line: -- --space=/path/to/scene.glb  (a local file)
##   3. the start page (plan M6.10), whose sample card opens the plaza:
##      the repo's samples/plaza/scene.glb from a checkout, else the copy
##      bundled with the app (res://spaces/plaza/scene.glb), offline.
## While the start page shows there is no 3D world: no space loaded, 3D
## rendering off, avatar and touch stick off, low-processor mode on.
## Add -- --debug-overlay to start with the frame-time overlay shown (F3 or a
## three-finger tap toggles it). In rooms you are -- --name=<name> (default
## Guest) with -- --avatar=<ada|bo|cy|dee>.
## -- --texture-streaming=on|off saves that setting for the next launch.

const BUNDLED_SPACE := "res://spaces/plaza/scene.glb"
## Spawn for local files, which have no manifest.
const HOME_SPAWN := "lobby"

var runtime: SpaceRuntime
var shell: BrowserShell
var avatar: AvatarController
var respawner: Respawner
var presence: PresenceSync
var chat: ChatPanel
var quality: QualityManager
var tabs: Tabs
var tab_strip: TabStrip
var start_page: StartPage
var history_sheet: HistorySheet
var touch: TouchControls
## Start page colour over the world while a space opens; fades out when it
## is in (motion spec: open a space, back and forward).
var curtain: ColorRect
## Start-up arguments in place of the command line (tests).
var args_override := PackedStringArray()
var _typing := {}  # which text fields have focus
var _thumbnail_source := ""
## HUD root inset from notches and rounded corners; all on-screen UI goes here.
var ui: SafeArea


func _ready() -> void:
	curtain = ColorRect.new()
	curtain.name = "Curtain"
	curtain.color = Ui.color(&"bg")
	curtain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	curtain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	$HUD.add_child(curtain)
	ui = SafeArea.new()
	ui.name = "SafeArea"
	$HUD.add_child(ui)
	$HUD/Status.reparent(ui, false)
	var overlay := DebugOverlay.new()
	add_child(overlay)
	if "--debug-overlay" in OS.get_cmdline_user_args():
		overlay.toggle()
	_status("3D Webspace · Godot %s · %s" % [
		Engine.get_version_info().string,
		RenderingServer.get_current_rendering_driver_name(),
	])

	var streaming := _arg("--texture-streaming=")
	if streaming in ["on", "off"]:
		UserSettings.set_texture_streaming(streaming == "on")
		_status("texture streaming %s from the next start" % streaming)
	quality = QualityManager.new()
	quality.name = "Quality"
	add_child(quality)
	overlay.quality = quality

	runtime = SpaceRuntime.new()
	runtime.name = "SpaceRuntime"
	add_child(runtime)
	overlay.chunks = runtime.chunks
	if runtime.chunks:
		runtime.chunks.chunk_loaded.connect(func(_id: String, root: Node3D) -> void: quality.apply_to_scene(root))
	runtime.loaded.connect(_on_space_loaded)
	runtime.teleport_requested.connect(func(xf: Transform3D) -> void: avatar.teleport(xf))
	runtime.failed.connect(func(kind: String, msg: String, url: String) -> void:
		Motion.hide(curtain, Motion.Kind.FADE)
		_status("%s: %s (%s)" % [url, msg, kind]))
	runtime.thumbnail_ready.connect(func(path: String) -> void: _thumbnail_source = path)
	runtime.state_changed.connect(_on_runtime_state)

	shell = BrowserShell.new()
	shell.name = "Shell"
	shell.runtime = runtime
	ui.add_child(shell)

	_spawn_avatar()
	shell.typing_changed.connect(func(typing: bool) -> void: _set_typing(&"address", typing))
	shell.home_requested.connect(go_home)
	shell.history_requested.connect(show_history)
	_start_presence()
	_build_places_ui()

	var links := DeepLinks.new()
	links.name = "DeepLinks"
	add_child(links)
	links.opened.connect(_open_address)

	var url := _arg("--url=")
	if url == "" and args_override.is_empty():
		url = links.launch_link
	if url != "":
		_open_address(url)
		return
	var path := _arg("--space=")
	if path != "":
		_open_file(path, path.get_file())
		return
	_show_start_page(true)
	start_page.appear()


func _exit_tree() -> void:
	# Start page settings are app-wide; leave them as they were.
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false


func _build_places_ui() -> void:
	tabs = Tabs.new()
	tabs.name = "Tabs"
	add_child(tabs)
	tabs.attach(runtime, avatar)
	tabs.start_page_wanted.connect(_show_start_page)
	start_page = StartPage.new()
	start_page.visible = false
	ui.add_child(start_page)
	start_page.open_requested.connect(_open_address)
	start_page.sample_requested.connect(open_sample)
	start_page.history_requested.connect(show_history)
	tab_strip = TabStrip.new()
	ui.add_child(tab_strip)
	tab_strip.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE)
	tab_strip.attach(tabs)
	history_sheet = HistorySheet.new()
	ui.add_child(history_sheet)
	history_sheet.open_requested.connect(_open_address)
	get_viewport().size_changed.connect(_layout_top)
	Ui.scale_changed.connect(func(_s: float) -> void: _layout_top())
	_layout_top()


## Tab strip on larger screens only; the bar and start page sit under it.
func _layout_top() -> void:
	var compact := Ui.is_compact(get_viewport())
	tab_strip.visible = not compact
	var top := tab_strip.get_combined_minimum_size().y if tab_strip.visible else 0.0
	start_page.offset_top = top
	shell.bar.offset_top = top + Ui.dp(8)
	shell.bar.offset_bottom = shell.bar.offset_top + shell.bar.get_combined_minimum_size().y


## Home: the current tab shows the start page.
func go_home() -> void:
	tabs.go_home()


func show_history() -> void:
	history_sheet.open()


## The bundled sample (plaza), which needs no network.
func open_sample() -> void:
	var path := _local_space_path()
	if path.is_empty():
		_status("The sample is missing. Run: python3 samples/plaza/generate.py")
		return
	_open_file(path, "Plaza")


func _show_start_page(on: bool) -> void:
	get_viewport().disable_3d = on
	OS.low_processor_usage_mode = on
	avatar.visible = not on
	touch.visible = not on
	shell.bar.visible = not on
	if on:
		avatar.process_mode = Node.PROCESS_MODE_DISABLED
		curtain.visible = true
		curtain.modulate.a = 1.0
		start_page.refresh()
		Motion.show(start_page, Motion.Kind.FADE)
		if not Platform.is_mobile():
			start_page.focus_address.call_deferred()
		_status("")
	else:
		Motion.hide(start_page, Motion.Kind.FADE, Motion.FAST)


## Tab shortcuts (plan M6.3): Ctrl+T new, Ctrl+W close, Ctrl+Tab next,
## Ctrl+Shift+Tab previous.
func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or not (k.ctrl_pressed or k.meta_pressed):
		return
	match k.keycode:
		KEY_T:
			tabs.new_tab()
		KEY_W:
			tabs.close_tab()
		KEY_TAB:
			tabs.cycle(-1 if k.shift_pressed else 1)
		_:
			return
	get_viewport().set_input_as_handled()


func _on_runtime_state(s: SpaceRuntime.State) -> void:
	# Leaving a space for another (Back, Forward, a portal): fade to the
	# start page colour, and back in when the new space is ready.
	if s == SpaceRuntime.State.RESOLVING and runtime.current_root and not curtain.visible:
		Motion.show(curtain, Motion.Kind.FADE, Motion.SLOW)


func _spawn_avatar() -> void:
	avatar = AvatarController.new()
	avatar.name = "Avatar"
	avatar.process_mode = Node.PROCESS_MODE_DISABLED  # until a space is in
	add_child(avatar)
	var chosen := StringName(_arg("--avatar="))
	var model := AvatarCatalog.scene(chosen if AvatarCatalog.MODELS.has(chosen) else AvatarCatalog.DEFAULT)
	if model:
		avatar.set_model(model)
	respawner = Respawner.new()
	respawner.avatar = avatar
	add_child(respawner)
	touch = TouchControls.new()
	touch.move_input = avatar.input
	ui.add_child(touch)


func _start_presence() -> void:
	presence = PresenceSync.new()
	presence.name = "Presence"
	var who := _arg("--name=")
	if who != "":
		presence.display_name = who
	var model := _arg("--avatar=")
	if AvatarCatalog.MODELS.has(StringName(model)):
		presence.avatar_url = "builtin:" + model
	add_child(presence)
	presence.attach(runtime, avatar)
	chat = ChatPanel.new()
	chat.name = "Chat"
	chat.presence = presence
	ui.add_child(chat)
	chat.typing_changed.connect(func(typing: bool) -> void: _set_typing(&"chat", typing))
	presence.room_state_changed.connect(func(state: String, msg: String) -> void:
		if state == "stopped" and msg != "":
			_status("Room: %s" % msg))


func _set_typing(field: StringName, typing: bool) -> void:
	if typing:
		_typing[field] = true
	else:
		_typing.erase(field)
	avatar.input.suspended = not _typing.is_empty()


func _on_space_loaded(url: String, manifest: Dictionary, root: Node3D, spawn: Transform3D, info: SpaceInfo) -> void:
	quality.apply_to_scene(root)
	if url == "":  # a local file: no manifest spawn, use the home default
		spawn = info.pick_spawn("", HOME_SPAWN)
	avatar.set_gravity(absf(float(manifest.get("gravity", -9.81))))
	avatar.teleport(spawn)
	avatar.process_mode = Node.PROCESS_MODE_INHERIT
	respawner.configure(info, spawn)
	_status("%s · %s" % [manifest.get("title", ""), url if url != "" else "local file"])
	Motion.hide(curtain, Motion.Kind.FADE, Motion.SLOW)
	if url != "":
		Places.record_visit(url, String(manifest.get("title", "")), _thumbnail_source)
	_thumbnail_source = ""


func _open_address(url: String) -> void:
	_show_start_page(false)
	shell.show_address(url)
	_thumbnail_source = ""
	runtime.open(url)


func _open_file(path: String, title: String) -> void:
	_show_start_page(false)
	runtime.open_file(path, title)


func _arg(prefix: String) -> String:
	for arg in (args_override if not args_override.is_empty() else OS.get_cmdline_user_args()):
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	# A deep link arrives as a plain argument on desktop (registered handler).
	if prefix == "--url=" and args_override.is_empty():
		for arg in OS.get_cmdline_args():
			if DeepLinks.is_deep_link(arg):
				return arg
	return ""


func _local_space_path() -> String:
	var repo_sample := ProjectSettings.globalize_path("res://").path_join("../samples/plaza/scene.glb").simplify_path()
	if not OS.has_feature("template") and FileAccess.file_exists(repo_sample):
		return repo_sample
	if FileAccess.file_exists(BUNDLED_SPACE):
		return BUNDLED_SPACE
	return ""


func _status(text: String) -> void:
	ui.get_node("Status").text = text
	if text != "":
		print(text)
