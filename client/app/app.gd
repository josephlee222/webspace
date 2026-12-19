class_name App
extends Node3D
## The app's composition root (UI structure plan, S4; was shell/main.gd):
## makes the runtime, the shell, the avatar, presence and the HUD, mounts
## the screens and wires them together. It holds no UI logic of its own:
##   AppNavigation   start page or space, opening, Home, Back, launch
##   HudController   HUD slots, touch controls, orientation, status line
##   AppCommands     shortcuts, menu items, address sheet chips
##
## Start-up arguments (after --): --url=<address> or a webspace:// link,
## --space=<file.glb>, --name=<name>, --avatar=<ada|bo|cy|dee>,
## --debug-overlay (start with the debug card), --texture-streaming=on|off.

var runtime: SpaceRuntime
var shell: BrowserShell
var avatar: AvatarController
var respawner: Respawner
var presence: PresenceSync
var chat: ChatPanel
var quality: QualityManager
## The open space's sky, sun, ambient light, fog and edges.
var space_look: SpaceEnvironment
var effects: SpaceEffects  # the open space's water, lamps and logic
var tabs: Tabs
var tab_strip: TabStrip
var touch: TouchControls
var hud: HudLayout
var overlay: DebugMenu
var mouse_look: MouseLook
var instance: SingleInstance
var window_state: WindowState
var lifecycle: AppLifecycle
var memory_watch: MemoryWatch
var nav: AppNavigation
var hud_controller: HudController
var commands: AppCommands
## Where routed screens go (Router.mount).
var screens: Control
## HUD root inset from notches and rounded corners; all on-screen UI goes here.
var ui: SafeArea
## Settings file (tests point it elsewhere).
var settings_path := UserSettings.PATH
## Start-up arguments in place of the command line (tests).
var args_override := PackedStringArray()
## Asset cache folder in place of the platform's (tests); "" for the platform's.
var cache_dir := ""

## Screens, opened through the Router.
var start_page: StartScreen:
	get:
		return Router.screen(&"start")
var history_screen: HistoryScreen:
	get:
		return Router.screen(&"history")
var settings: SettingsScreen:
	get:
		return Router.screen(&"settings")
var menu: MenuScreen:
	get:
		return Router.screen(&"menu")
## The open "Download on mobile data?" question, for tests.
var download_dialog: Dialog:
	get:
		return (Router.screen(&"download") as DownloadScreen).dialog if Router.is_open(&"download") else null


func _ready() -> void:
	if AppNavigation.hand_off_to_running_app(self):
		return
	InputRemap.load_saved(settings_path)
	nav = AppNavigation.new(self)
	hud_controller = HudController.new(self)
	commands = AppCommands.new(self)
	for part: Node in [nav, hud_controller, commands]:
		add_child(part)
	$HUD.add_child(nav.curtain)
	ui = B.named(SafeArea.new(), "SafeArea")
	$HUD.add_child(ui)
	DebugLog.install()  # from the start, so the debug menu's Log tab has start-up lines
	# Cold start time (Android review P7): for the smoke test and the debug menu.
	RenderingServer.frame_post_draw.connect(func() -> void:
		overlay.model.startup_ms = Platform.uptime_ms()
		print("webspace: first frame %d ms" % overlay.model.startup_ms), CONNECT_ONE_SHOT)
	overlay = DebugMenu.new()
	add_child(overlay)
	if "--debug-overlay" in OS.get_cmdline_user_args():
		overlay.set_mode(DebugMenu.Mode.COMPACT)
	hud_controller.status("3D Webspace · Godot %s · %s" % [
		Engine.get_version_info().string, RenderingServer.get_current_rendering_driver_name()])
	var streaming := arg("--texture-streaming=")
	if streaming in ["on", "off"]:
		UserSettings.set_texture_streaming(streaming == "on")
		hud_controller.status("texture streaming %s from the next start" % streaming)
	_build_world()
	_build_ui()
	var app_settings := AppSettings.new(self)
	add_child(app_settings)
	app_settings.bind()
	var links := B.named(DeepLinks.new(), "DeepLinks") as DeepLinks
	add_child(links)
	links.opened.connect(nav.open_address)
	if instance:
		instance.link_received.connect(nav.open_handed_link)
	nav.launch(links)


## The runtime, quality, the space's look, avatar, touch controls, presence
## and lifecycle.
func _build_world() -> void:
	quality = B.named(QualityManager.new(), "Quality")
	add_child(quality)
	overlay.model.quality = quality
	runtime = B.named(SpaceRuntime.new(), "SpaceRuntime")
	runtime.cache_dir = cache_dir
	add_child(runtime)
	overlay.model.chunks = runtime.chunks
	if runtime.chunks:
		runtime.chunks.chunk_loaded.connect(func(_id: String, root: Node3D) -> void: quality.apply_to_scene(root))
	runtime.teleport_requested.connect(func(xf: Transform3D) -> void: avatar.teleport(xf))
	space_look = B.named(SpaceEnvironment.new(), "SpaceLook")
	add_child(space_look)
	space_look.attach($WorldEnvironment, $Sun)
	space_look.edges_changed.connect(quality.set_crisp_edges)
	runtime.loaded.connect(func(_url: String, m: Dictionary, _root: Node3D, _at: Transform3D, _info: SpaceInfo) -> void:
		space_look.apply(m))
	runtime.closed.connect(space_look.reset)
	runtime.sky_ready.connect(space_look.show_sky_image)
	runtime.sky_faces_ready.connect(space_look.show_sky_faces)
	space_look.set_quality(quality.tier)
	quality.tier_changed.connect(space_look.set_quality)
	shell = B.named(BrowserShell.new(), "Shell")
	shell.space.attach(runtime)
	shell.portal_card.model.attach(runtime)
	ui.add_child(shell)
	hud = HudLayout.new()
	ui.add_child(hud)
	avatar = B.named(AvatarController.new(), "Avatar")
	avatar.process_mode = Node.PROCESS_MODE_DISABLED  # until a space is in
	add_child(avatar)
	var chosen := StringName(arg("--avatar="))
	var model := AvatarCatalog.scene(chosen if AvatarCatalog.MODELS.has(chosen) else AvatarCatalog.DEFAULT)
	if model:
		avatar.set_model(model)
	respawner = Respawner.new()
	respawner.avatar = avatar
	add_child(respawner)
	touch = TouchControls.new()
	touch.move_input = avatar.input
	ui.add_child(touch)
	ui.move_child(touch, hud.get_index())  # under the HUD's buttons
	presence = B.named(PresenceSync.new(), "Presence")
	presence.identity = IdentityStore.new()
	if arg("--name=") != "":
		presence.display_name = arg("--name=")
	if AvatarCatalog.MODELS.has(StringName(arg("--avatar="))):
		presence.avatar_url = "builtin:" + arg("--avatar=")
	add_child(presence)
	presence.attach(runtime, avatar)
	effects = B.named(SpaceEffects.new(), "SpaceEffects")
	add_child(effects)
	effects.attach(runtime, avatar, space_look, quality, presence)
	presence.problem.connect(func(kind: String, msg: String) -> void:
		if kind != "ok":
			hud_controller.status("Room: %s %s" % [kind, msg]))
	chat = B.named(ChatPanel.new(), "Chat")
	chat.presence = presence
	UiStack.track(chat, UiStack.Layer.SHEET)  # Back closes the composer first
	ui.add_child(chat)
	overlay.attach(runtime, presence, respawner)
	quality.activity_source = presence.anyone_moving
	space_look.clock = presence.now_unix
	memory_watch = B.named(MemoryWatch.new(), "MemoryWatch")
	memory_watch.poll = Platform.is_mobile()
	add_child(memory_watch)
	memory_watch.low_memory.connect(nav.trim_memory)
	lifecycle = AppLifecycle.new()
	add_child(lifecycle)
	lifecycle.paused.connect(presence.on_paused)
	lifecycle.resumed.connect(presence.on_resumed)
	lifecycle.paused.connect(touch.release_all)


## Tabs, the screens host, the HUD's slots and the desktop's mouse look.
func _build_ui() -> void:
	tabs = B.named(Tabs.new(), "Tabs")
	add_child(tabs)
	tabs.attach(runtime, avatar)
	screens = B.named(Control.new(), "Screens")
	screens.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(screens)
	screens.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Router.mount(screens)
	# The error page sits under the top bar, so Back and the address work.
	var under := B.named(Control.new(), "ScreensUnderHud") as Control
	under.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(under)
	ui.move_child(under, shell.get_index() + 1)
	under.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Router.mount(under, &"under_hud")
	tab_strip = TabStrip.new()
	ui.add_child(tab_strip)
	tab_strip.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE)
	tab_strip.attach(tabs)
	mouse_look = MouseLook.new()
	add_child(mouse_look)
	mouse_look.gate = func() -> bool:
		return (runtime.state == SpaceRuntime.State.READY and not nav.on_start and UiStack.top() == null
			and not Router.is_open(&"error"))
	overlay.mode_changed.connect(func(m: DebugMenu.Mode) -> void:
		if m == DebugMenu.Mode.FULL:
			mouse_look.release())
	nav.attach()
	commands.attach()
	hud_controller.build()
	shell.history_requested.connect(Router.open.bind(&"history", {}))
	shell.settings_requested.connect(show_settings)
	ui.move_child(screens, -1)  # sheets, pages and menus draw over the HUD


func show_settings(section: String) -> void:
	Router.open(&"settings", {section = section})


func go_home() -> void:
	nav.go_home()


## Android Back (and the browser-style Back key): the Router closes the top
## screen or overlay, else AppNavigation.back_without_overlays().
func handle_back() -> void:
	Router.back()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		handle_back()


func _exit_tree() -> void:
	# Start page settings are app-wide; leave them as they were.
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false
	DebugLog.uninstall()
	Router.reset()
	AppState.reset()


## A start-up argument's value ("" when not given).
func arg(prefix: String) -> String:
	return AppNavigation.launch_arg(prefix, args_override)

