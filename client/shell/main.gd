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
## Add -- --debug-overlay to start with the debug card shown (F3 or a
## three-finger tap cycles card, full debug panel and hidden). In rooms you are -- --name=<name> (default
## Guest) with -- --avatar=<ada|bo|cy|dee>.
## -- --texture-streaming=on|off saves that setting for the next launch.
## With Settings > When the app opens > Last space, the last space opens
## instead of the start page.
##
## Layout (plan M6.11): the HUD controls register with a HudLayout slot,
## which places them for phones (compact) or larger screens. Android Back
## closes the topmost sheet, then goes back, then home, then quits.

const BUNDLED_SPACE := "res://spaces/plaza/scene.glb"
const STATUS_SECONDS := 6.0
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
## History (a Screen, opened through the Router).
var history_screen: HistoryScreen:
	get:
		return Router.screen(&"history")
var touch: TouchControls
var hud: HudLayout
var jump_button: RoundButton
var stick_hint: Label
var room_notice: RoomNotice
var settings: SettingsScreen
var overlay: DebugPanel
## The app menu (a Screen, opened through the Router).
var menu: MenuScreen:
	get:
		return Router.screen(&"menu")
## Where routed screens go (Router.mount).
var screens: Control
var mouse_look: MouseLook
var instance: SingleInstance
var window_state: WindowState
var lifecycle: AppLifecycle
## When the last "Press Back again to leave" was shown (msec), or 0.
var _back_armed_msec := 0
const BACK_AGAIN_MS := 2000
## The jump button's touch size, and how big it is drawn on phones (P1).
const JUMP_DP := 80.0
const JUMP_DP_COMPACT := 68.0
var _recapture := false  # the menu was opened from captured look
## Settings file (tests point it elsewhere).
var settings_path := UserSettings.PATH
## Start page colour over the world while a space opens; fades out when it
## is in (motion spec: open a space, back and forward).
var curtain: ColorRect
## Start-up arguments in place of the command line (tests).
var args_override := PackedStringArray()
var _typing := {}  # which text fields have focus
var _on_start := false  # the start page is up (or fading in)
var _camera_follows := true  # Settings > Controls > Camera follows
## Spaces on phones only; tablets and the start page rotate (review U9).
var landscape_locked := false
## Low-memory warnings from the OS (review P6).
var memory_watch: MemoryWatch
## The open "Download on mobile data?" question, for tests.
var download_dialog: Dialog
var _status_id := 0
var _thumbnail_source := ""
## HUD root inset from notches and rounded corners; all on-screen UI goes here.
var ui: SafeArea


func _ready() -> void:
	if _hand_off_to_running_app():
		return
	InputRemap.load_saved(settings_path)
	curtain = ColorRect.new()
	curtain.name = "Curtain"
	curtain.color = Ui.color(&"bg")
	Ui.colors_changed.connect(_on_colors_changed)
	curtain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	curtain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	$HUD.add_child(curtain)
	ui = SafeArea.new()
	ui.name = "SafeArea"
	$HUD.add_child(ui)
	$HUD/Status.reparent(ui, false)
	DebugLog.install()  # from the start, so the debug menu's Log tab has start-up lines
	RenderingServer.frame_post_draw.connect(_on_first_frame, CONNECT_ONE_SHOT)
	overlay = DebugPanel.new()
	add_child(overlay)
	if "--debug-overlay" in OS.get_cmdline_user_args():
		overlay.set_mode(DebugPanel.Mode.COMPACT)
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
	runtime.download_gate = confirm_large_download
	runtime.download_declined.connect(_on_download_declined)

	shell = BrowserShell.new()
	shell.name = "Shell"
	shell.runtime = runtime
	ui.add_child(shell)
	hud = HudLayout.new()
	ui.add_child(hud)

	_spawn_avatar()
	shell.typing_changed.connect(func(typing: bool) -> void: _set_typing(&"address", typing))
	shell.home_requested.connect(go_home)
	shell.history_requested.connect(show_history)
	_start_presence()
	overlay.attach(runtime, presence, respawner)
	quality.activity_source = presence.anyone_moving
	memory_watch = MemoryWatch.new()
	memory_watch.name = "MemoryWatch"
	memory_watch.poll = Platform.is_mobile()
	add_child(memory_watch)
	memory_watch.low_memory.connect(_on_low_memory)
	lifecycle = AppLifecycle.new()
	add_child(lifecycle)
	lifecycle.paused.connect(presence.on_paused)
	lifecycle.resumed.connect(presence.on_resumed)
	lifecycle.paused.connect(func() -> void:
		if touch:
			touch.release_all())
	_build_places_ui()
	_build_hud()
	_build_desktop()
	_build_settings()

	var links := DeepLinks.new()
	links.name = "DeepLinks"
	add_child(links)
	links.opened.connect(_open_address)
	if instance:
		instance.link_received.connect(_on_handed_link)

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
	var last := launch_space(settings_path)
	if args_override.is_empty() and last != "":
		_open_address(last)
		return
	_show_start_page(true)
	start_page.appear()


## The space to open at launch from settings ("" = the start page).
static func launch_space(path := UserSettings.PATH) -> String:
	if UserSettings.get_value(UserSettings.OPEN_AT_LAUNCH, path) != "last":
		return ""
	return String(UserSettings.get_value(UserSettings.LAST_SPACE, path))


func _exit_tree() -> void:
	# Start page settings are app-wide; leave them as they were.
	get_viewport().disable_3d = false
	OS.low_processor_usage_mode = false
	DebugLog.uninstall()
	Router.reset()
	AppState.in_space = false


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
	start_page.settings_requested.connect(func() -> void: show_settings(""))
	tab_strip = TabStrip.new()
	ui.add_child(tab_strip)
	tab_strip.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE)
	tab_strip.attach(tabs)
	(Router.model(&"history") as HistoryModel).open_requested.connect(_open_address)
	get_viewport().size_changed.connect(_layout_top)
	Ui.scale_changed.connect(func(_s: float) -> void: _layout_top())


## Tab strip on larger screens only; the HUD and start page sit under it.
func _layout_top() -> void:
	var compact := Ui.is_compact(get_viewport())
	tab_strip.visible = not compact
	var top := tab_strip.get_combined_minimum_size().y if tab_strip.visible else 0.0
	start_page.offset_top = top
	hud.top_inset = top


## Puts the in-space controls in their HUD slots (plan M6.11).
func _build_hud() -> void:
	hud.register(shell.bar, HudLayout.Slot.TOP)
	hud.register(chat.people_chip, HudLayout.Slot.TOP_END)
	hud.register(chat.log_root, HudLayout.Slot.LOG)
	jump_button = RoundButton.make(&"chevrons-up", "Jump", JUMP_DP)
	jump_button.name = "Jump"
	jump_button.action = InputActions.JUMP
	hud.register(jump_button, HudLayout.Slot.THUMB)
	hud.register(chat.chat_button, HudLayout.Slot.THUMB)
	hud.register(chat.people_button, HudLayout.Slot.THUMB)
	# Over the world, like the chat log: readable on a light floor (U7).
	stick_hint = Text.line("Move: touch anywhere on the left", &"OutlinedCaptionLabel")
	stick_hint.name = "StickHint"
	stick_hint.clip_text = false
	stick_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.register(stick_hint, HudLayout.Slot.HINT)
	touch.stick_used.connect(func() -> void:
		stick_hint.set_meta(&"used", true)
		_update_touch())
	room_notice = RoomNotice.new()
	ui.add_child(room_notice)
	room_notice.attach(presence)
	room_notice.home_requested.connect(go_home)
	hud.register(room_notice.banner, HudLayout.Slot.BANNER)
	# Sheets draw over the HUD: the address sheet leaves the shell for the top.
	shell.address_sheet.reparent(ui, false)
	ui.move_child(chat, -1)
	hud.compact_changed.connect(_set_compact)
	shell.error_page.visibility_changed.connect(_update_touch)
	InputMode.changed.connect(_on_input_mode)
	get_viewport().size_changed.connect(_apply_orientation)
	shell.portal_card.shown_changed.connect(func(on: bool) -> void:
		hud.hold(&"portal", on)
		if on:
			shell.portal_card.set_right_clearance(hud.thumb_clearance()))
	_layout_top()
	_set_compact(Ui.is_compact(get_viewport()))
	_update_touch()


func _set_compact(on: bool) -> void:
	# Phones: a smaller jump disc, as easy to hit as before (P1).
	jump_button.diameter = JUMP_DP_COMPACT if on else JUMP_DP
	jump_button.touch_dp = JUMP_DP
	shell.set_compact(on)
	chat.set_compact(on)
	shell.portal_card.set_compact(on)


## Touch stick, jump and the hint: on touch screens, in a space, not while
## typing, and not after keyboard or gamepad input until the next touch
## (review U3).
func _update_touch() -> void:
	if jump_button == null:
		return
	var error := shell.error_page.visible
	var touch_mode := (touch.always_show or TouchControls.has_touch()) and InputMode.wants_touch_controls()
	var on := touch_mode and not _on_start and _typing.is_empty() and not error
	# The error page sits under the top bar; the world's controls go.
	hud.slot(HudLayout.Slot.THUMB).visible = not error
	hud.slot(HudLayout.Slot.LOG).visible = not error
	touch.visible = on
	jump_button.visible = on
	stick_hint.visible = on and not stick_hint.has_meta(&"used")


## Spaces are landscape on phones; the start page, tablets and foldables
## when unfolded turn freely (review U9). Runs again when the window
## resizes, as a fold or unfold does.
func _apply_orientation() -> void:
	var lock := not _on_start and Ui.is_compact(get_viewport())
	if lock != landscape_locked:
		landscape_locked = lock
		Platform.lock_landscape(lock)


func _on_input_mode(_kind: int) -> void:
	_update_touch()
	_update_camera_follow()


## The camera swings behind the avatar while walking with the touch stick
## or a gamepad (setting "Camera follows"); mouse and keys steer it
## themselves (review U2).
func _update_camera_follow() -> void:
	if avatar and avatar.camera_rig:
		var analog := InputMode.current in [InputMode.Kind.TOUCH, InputMode.Kind.PAD]
		avatar.camera_rig.follow = _camera_follows and analog


## Desktop: one app per user. With a running one, hand it our link and quit.
## Only in exported builds (or with -- --single-instance), so editor runs and
## tests can start several.
func _hand_off_to_running_app() -> bool:
	var wanted := "--single-instance" in OS.get_cmdline_user_args() or OS.has_feature("template")
	if not args_override.is_empty() or not wanted or not SingleInstance.supported():
		return false
	instance = SingleInstance.new()
	add_child(instance)
	if instance.hand_off(_arg("--url=")):
		get_tree().quit()
		return true
	instance.become_primary()
	window_state = WindowState.new()
	window_state.path = settings_path
	add_child(window_state)
	return false


func _build_desktop() -> void:
	screens = Control.new()
	screens.name = "Screens"
	screens.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(screens)
	screens.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Router.mount(screens)
	Router.fallback_back = _back_without_overlays
	(Router.model(&"menu") as MenuModel).command.connect(run_command)
	shell.menu_requested.connect(open_menu)
	mouse_look = MouseLook.new()
	add_child(mouse_look)
	mouse_look.gate = func() -> bool:
		return (
			runtime.state == SpaceRuntime.State.READY and not _on_start and UiStack.top() == null
			and not shell.error_page.visible
		)
	overlay.mode_changed.connect(func(m: DebugPanel.Mode) -> void:
		if m == DebugPanel.Mode.FULL:
			mouse_look.release())
	mouse_look.released_by_menu.connect(func() -> void:
		Router.open(&"menu", {in_space = true})
		_recapture = true)


func _build_settings() -> void:
	settings = SettingsScreen.new()
	settings.path = settings_path
	settings.runtime = runtime
	settings.identity = presence.identity
	ui.add_child(settings)
	settings.changed.connect(apply_setting)
	shell.settings_requested.connect(show_settings)
	for key: String in UserSettings.DEFAULTS:
		apply_setting(key, UserSettings.get_value(key, settings_path))


func show_settings(section: String) -> void:
	settings.open(section)


## Applies one setting live (SettingsScreen.changed, and every setting at
## start-up).
func apply_setting(key: String, value: Variant) -> void:
	match key:
		UserSettings.UI_SCALE:
			Ui.set_ui_scale(float(value))
		UserSettings.REDUCE_MOTION:
			Motion.refresh_reduce_motion()
		UserSettings.THEME:
			Ui.set_scheme(UiTokens.scheme_from_id(String(value)))
		UserSettings.SPACE_COLORS:
			Ui.set_space_colors(bool(value))
		UserSettings.DISPLAY_NAME:
			if _arg("--name=") == "":
				presence.display_name = String(value)
		UserSettings.AVATAR:
			if _arg("--avatar=") == "" and AvatarCatalog.MODELS.has(StringName(value)):
				presence.avatar_url = "builtin:" + String(value)
				var model := AvatarCatalog.scene(StringName(value))
				if model:
					avatar.set_model(model)
		UserSettings.GRAPHICS:
			quality.setup(QualityManager.tier_named(String(value)))
		UserSettings.FRAME_RATE:
			quality.frame_rate = String(value)
		UserSettings.RENDER_SCALE:
			quality.user_max_scale = float(value)
		UserSettings.SHOW_FPS:
			overlay.rest_mode = DebugPanel.Mode.COMPACT if bool(value) else DebugPanel.Mode.HIDDEN
			if overlay.mode != DebugPanel.Mode.FULL and not "--debug-overlay" in OS.get_cmdline_user_args():
				overlay.set_mode(overlay.rest_mode)
		UserSettings.LOOK_SPEED:
			avatar.input.look_scale = float(value)
		UserSettings.INVERT_LOOK:
			avatar.input.invert_y = bool(value)
		UserSettings.CAMERA_FOLLOWS:
			_camera_follows = bool(value)
			_update_camera_follow()
		UserSettings.PORTAL_DELAY:
			shell.portal_card.delay = float(value)
		UserSettings.SEPARATE_IDENTITY:
			presence.identity.separate = bool(value)
		UserSettings.CLICK_TO_LOOK:
			mouse_look.enabled = bool(value)
		UserSettings.DEV_TOOLS:
			overlay.dev_tools = bool(value) or not OS.has_feature("template")
		UserSettings.HAPTICS:
			Haptics.enabled = bool(value)
		UserSettings.CHAT_OVERLAY:
			chat.overlay = String(value)
		UserSettings.CRASH_REPORTS, UserSettings.CRASH_SERVER:
			var crashes := get_tree().root.get_node_or_null(^"CrashReports") as CrashReporter
			if crashes:
				crashes.upload_pending()


## Android Back (and the browser-style Back key): the Router closes the
## top screen or overlay (Router.back()), else _back_without_overlays().
func handle_back() -> void:
	Router.back()


## Back with nothing open: back a space, else to the start page, else
## leave the app.
func _back_without_overlays() -> void:
	if not _on_start and runtime.history and runtime.history.can_back():
		runtime.back()
	elif not _on_start:
		# No history: one Back is easy to hit by accident (edge swipes while
		# walking), so the first one only warns (review U1).
		var now := Time.get_ticks_msec()
		if _back_armed_msec > 0 and now - _back_armed_msec <= BACK_AGAIN_MS:
			_back_armed_msec = 0
			go_home()
		else:
			_back_armed_msec = now
			Snackbar.say("Press Back again to leave", "", Callable(), BACK_AGAIN_MS / 1000.0, true)
	else:
		# Android apps go to the background on Back; desktops quit (B8).
		Platform.move_to_background(get_tree())


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		handle_back()


## Home: the current tab shows the start page.
## Shares the open space's https address (review U11): the system share
## sheet on Android, else the clipboard. The address opens wsd's page with
## an "Open in 3D Webspace" button, so it works with or without the app.
## Returns how it went: "sheet", "copied" or "" (nothing open).
func share_space() -> String:
	var link := shell.bookmark_address()
	if link == "":
		return ""
	var title := String(runtime.current_manifest.get("title", ""))
	if Platform.share_text(link, title):
		return "sheet"
	DisplayServer.clipboard_set(link)
	Toast.say(ui, "Link copied")
	return "copied"


## Mobile data and a space over 20 MB: show its size and ask first
## (review U8). `metered` is for tests.
func confirm_large_download(url: String, title: String, bytes: int, metered := Platform.is_metered()) -> bool:
	if not metered or not bool(UserSettings.get_value(UserSettings.ASK_LARGE_DOWNLOADS, settings_path)):
		return true
	var name_ := title if title != "" else Places.host_of(url)
	download_dialog = Dialog.confirm("Download %s on mobile data?" % String.humanize_size(bytes),
		"%s needs up to %s. Wi-Fi saves your data plan." % [name_, String.humanize_size(bytes)], "Download")
	download_dialog.open()
	var answer: Array = await download_dialog.chosen
	download_dialog = null
	return answer[0] == &"ok"


## The OS is short of memory: free far chunks, and say so in the log.
func _on_low_memory() -> void:
	Router.trim()
	if runtime.chunks:
		runtime.chunks.trim_memory()
	print("webspace: low memory, streaming radius halved for %d s" % int(ChunkStreamer.RELAX_AFTER_S))


func _on_download_declined(_url: String) -> void:
	if runtime.current_root:
		Motion.hide(curtain, Motion.Kind.FADE)  # stay in the open space
	else:
		go_home()


func go_home() -> void:
	tabs.go_home()


func show_history() -> void:
	Router.open(&"history")


## The bundled sample (plaza), which needs no network.
func open_sample() -> void:
	var path := _local_space_path()
	if path.is_empty():
		_status("The sample is missing. Run: python3 samples/plaza/generate.py")
		return
	_open_file(path, "Plaza")


func _show_start_page(on: bool) -> void:
	_on_start = on
	AppState.in_space = not on and runtime.state == SpaceRuntime.State.READY
	get_viewport().disable_3d = on
	OS.low_processor_usage_mode = on
	avatar.visible = not on
	shell.bar.visible = not on
	_apply_orientation()
	# Awake while in a space; the start page lets the screen sleep (B10).
	Platform.keep_screen_on(not on)
	if quality:
		quality.active = not on and runtime.state == SpaceRuntime.State.READY
	_back_armed_msec = 0
	if on:
		Ui.set_space_accent(Color(0, 0, 0, 0))  # the start page is the app's own look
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
	if hud:
		hud.in_space = false
		_update_touch()


## Shortcuts (Commands.LIST) the shell doesn't run itself.
func _unhandled_key_input(event: InputEvent) -> void:
	var id := Commands.match_event(event)
	if id != &"":
		run_command(id)
		get_viewport().set_input_as_handled()


## Esc or gamepad Start: close what is open, else the menu (desktop).
func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed(InputActions.MENU):
		return
	if UiStack.top():
		handle_back()
	else:
		open_menu()
	get_viewport().set_input_as_handled()


## Runs a command from a shortcut, the menu or a button.
func run_command(id: StringName) -> void:
	if id not in [&"resume", &"fullscreen", &"next_tab", &"previous_tab", &"bookmark", &"copy_link", &"share", &"reload"]:
		mouse_look.release()  # screens and fields need the pointer
	if shell.run_command(id):
		return
	match id:
		&"resume":
			if _recapture:
				mouse_look.capture()
		&"home":
			go_home()
		&"copy_link":
			var link := shell.bookmark_address()
			if link != "":
				DisplayServer.clipboard_set(link)
				Toast.say(ui, "Link copied")
		&"share":
			share_space()
		&"new_tab":
			tabs.new_tab()
		&"close_tab":
			tabs.close_tab()
		&"next_tab":
			tabs.cycle(1)
		&"previous_tab":
			tabs.cycle(-1)
		&"fullscreen":
			WindowState.toggle_fullscreen()
		&"quit":
			get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
			get_tree().quit()


func open_menu() -> void:
	_recapture = mouse_look.captured
	mouse_look.release()
	Router.open(&"menu", {in_space = runtime.current_root != null and not _on_start})


## A link from a second launch (SingleInstance): a new tab unless this one
## is on the start page.
func _on_handed_link(address: String) -> void:
	DisplayServer.window_move_to_foreground()
	if address == "":
		return
	if runtime.current_url != "" or runtime.current_file != "":
		tabs.new_tab()
	_open_address(address)


func _on_runtime_state(s: SpaceRuntime.State) -> void:
	# Leaving a space for another (Back, Forward, a portal): fade to the
	# start page colour, and back in when the new space is ready.
	if s == SpaceRuntime.State.RESOLVING and runtime.current_root and not curtain.visible:
		Motion.show(curtain, Motion.Kind.FADE, Motion.SLOW)
	# Chrome may fade only while exploring, never while loading or on errors.
	hud.in_space = s == SpaceRuntime.State.READY and not _on_start
	# The render scale learns only from frames in a space, never from a load.
	quality.active = s == SpaceRuntime.State.READY and not _on_start
	quality.reset_window()
	AppState.in_space = s == SpaceRuntime.State.READY and not _on_start
	if s == SpaceRuntime.State.READY:
		_apply_space_accent()


## The space's accent colour (manifest environment.accent) tints the UI
## while it is open; Ui checks contrast and the Space colours setting.
func _apply_space_accent() -> void:
	var hex := String(runtime.current_manifest.get("accent", ""))
	Ui.set_space_accent(Color.html(hex) if not _on_start and Color.html_is_valid(hex) else Color(0, 0, 0, 0))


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
	ui.move_child(touch, hud.get_index())  # under the HUD's buttons


func _start_presence() -> void:
	presence = PresenceSync.new()
	presence.name = "Presence"
	presence.identity = IdentityStore.new()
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
	presence.problem.connect(func(kind: String, msg: String) -> void:
		if kind != "ok":
			_status("Room: %s %s" % [kind, msg]))


func _set_typing(field: StringName, typing: bool) -> void:
	if typing:
		_typing[field] = true
	else:
		_typing.erase(field)
	avatar.input.suspended = not _typing.is_empty()
	_update_touch()


## Cold start time (Android review P7): logged for the smoke test and shown
## in the debug menu. Android flags apps that take over 5 s.
func _on_first_frame() -> void:
	var ms := Platform.uptime_ms()
	print("webspace: first frame %d ms" % ms)
	if overlay:
		overlay.startup_ms = ms


func _on_space_loaded(url: String, manifest: Dictionary, root: Node3D, spawn: Transform3D, info: SpaceInfo) -> void:
	print("webspace: space ready %s" % (url if url != "" else runtime.current_file))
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
		UserSettings.set_value(UserSettings.LAST_SPACE, url, settings_path)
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


## The one-line status at the bottom (also printed); it clears itself after
## STATUS_SECONDS so it never sits on the HUD.
func _status(text: String) -> void:
	var label: Label = ui.get_node("Status")
	label.text = text
	if text == "":
		return
	print(text)
	_status_id += 1
	var id := _status_id
	get_tree().create_timer(STATUS_SECONDS).timeout.connect(func() -> void:
		if id == _status_id and is_instance_valid(label):
			label.text = "")


# A method, not a lambda: connections to a method end when this node is freed.
func _on_colors_changed() -> void:
	curtain.color = Ui.color(&"bg")
