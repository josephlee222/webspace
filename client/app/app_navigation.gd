class_name AppNavigation
extends Node
## Where the app is: the start page or a space, opening addresses, files and
## the bundled sample, Home, Back with nothing open, links from the OS, the
## mobile-data question and what happens when a space is in.
##
## At start-up, first match wins (launch()):
##   1. command line: -- --url=<address>, or a webspace:// link (DeepLinks)
##   2. command line: -- --space=/path/to/scene.glb  (a local file)
##   3. Settings > When the app opens > Last space
##   4. the start page, whose sample card opens the bundled sample
##      (BundledSample: the plaza unless webspace/bundled_sample says
##      otherwise), offline.
## While the start page shows there is no 3D world: no space loaded, 3D
## rendering off, avatar and touch stick off, low-processor mode on.

## Spawn for local files, which have no manifest.
const HOME_SPAWN := "lobby"
const BACK_AGAIN_MS := 2000

var app: Node
## The start page is up (or fading in).
var on_start := false
## Start page colour over the world while a space opens; opens when it is in
## (motion spec: open a space, back and forward). A styled portal picks how it
## closes and opens (iris, warp, ...).
var curtain: TransitionCurtain
## Who somebody is in a browser, and handing them their key.
var visit: AppVisit

## When the last "Press Back again to leave" was shown (msec), or 0. Keeps a
## picture of spaces without their own.
var thumbnails: ViewThumbnails

var _back_armed_msec := 0
var _thumbnail_source := ""


func _init(owner_app: Node) -> void:
	app = owner_app
	name = "Navigation"
	curtain = B.named(TransitionCurtain.new(), "Curtain")
	curtain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Bind.on(curtain, Ui.colors_changed, _on_colors_changed)
	_on_colors_changed()


func _on_colors_changed() -> void:
	curtain.color = Ui.color(&"bg")


## The OS is short of memory: free closed screens and far chunks.
func trim_memory() -> void:
	Router.trim()
	if app.runtime.chunks:
		app.runtime.chunks.trim_memory()
	print("webspace: low memory, streaming radius halved for %d s" % int(ChunkStreamer.RELAX_AFTER_S))


## MouseLook's gate: an open space with nothing over it, or Walk here.
func mouse_look_allowed() -> bool:
	if app.creator.walking:
		return app.creator.look_allowed()
	return (app.runtime.state == SpaceRuntime.State.READY and not on_start and UiStack.top() == null
		and not Router.is_open(&"error"))


## Hooks the runtime and the screens that ask to open things.
func attach() -> void:
	var runtime: SpaceRuntime = app.runtime
	runtime.loaded.connect(_on_space_loaded)
	runtime.state_changed.connect(_on_runtime_state)
	runtime.portal_used.connect(_on_portal_used)
	runtime.elsewhere.connect(WebPage.leave)
	runtime.thumbnail_ready.connect(func(path: String) -> void: _thumbnail_source = path)
	thumbnails = B.named(ViewThumbnails.new(), "ViewThumbnails")
	add_child(thumbnails)
	thumbnails.attach(runtime)
	# "preview" portal surfaces show the pictures of places you've been
	app.effects.portals.thumbnail_lookup = Places.thumbnail_path
	runtime.failed.connect(func(kind: String, msg: String, url: String) -> void:
		curtain.open()
		Router.open(&"error", {kind = kind, message = msg, url = url})
		app.hud_controller.status("%s: %s (%s)" % [url, msg, kind]))
	var error := Router.model(&"error") as ErrorModel
	error.home_requested.connect(go_home)
	error.settings_requested.connect(app.show_settings)
	error.edit_address_requested.connect(app.shell.edit_address)
	error.dismissed.connect(func() -> void: Router.close(&"error"))
	runtime.download_gate = confirm_large_download
	runtime.download_declined.connect(_on_download_declined)
	var start := Router.model(&"start") as StartModel
	start.open_requested.connect(open_address)
	start.sample_requested.connect(open_sample)
	start.history_requested.connect(func() -> void: Router.open(&"history"))
	start.spaces_requested.connect(func(origin: String) -> void: Router.open(&"spaces", {origin = origin}))
	start.project_requested.connect(func(id: String) -> void: app.creator.open_project(id))
	start.new_space_requested.connect(func() -> void: Router.open(&"new_space"))
	(Router.model(&"spaces") as SpacesModel).open_requested.connect(open_address)
	(Router.model(&"site") as SiteModel).spaces_requested.connect(func(origin: String, here: String) -> void:
		Router.open(&"spaces", {origin = origin, here = here}))
	start.settings_requested.connect(app.show_settings.bind(""))
	(Router.model(&"history") as HistoryModel).open_requested.connect(open_address)
	(Router.model(&"space_info") as SpaceInfoModel).open_requested.connect(open_address)
	app.tabs.start_page_wanted.connect(show_start)
	app.shell.home_requested.connect(go_home)
	Router.fallback_back = back_without_overlays
	Router.about_handlers["start"] = func(_arg: String) -> void: go_home()
	Router.about_handlers["home"] = Router.about_handlers["start"]


## Opens what the app was started with, else the start page.
func launch(links: DeepLinks) -> void:
	visit = AppVisit.new(app)  # the settings are open by now
	add_child(visit)
	var url: String = app.arg("--url=")
	if url == "" and app.args_override.is_empty():
		url = links.launch_link
	if url != "":
		if DeepLinks.is_deep_link(url) and _is_question(url):
			show_start(true)  # something has to be behind it
		open_address(url)
		return
	var path: String = app.arg("--space=")
	if path != "":
		open_file(path, path.get_file())
		return
	var last := launch_space(app.settings_path)
	if app.args_override.is_empty() and last != "":
		open_address(last)
		return
	show_start(true)
	app.start_page.appear()


## The space to open at launch from settings ("" = the start page).
static func launch_space(path := UserSettings.PATH) -> String:
	if UserSettings.get_value(UserSettings.OPEN_AT_LAUNCH, path) != "last":
		return ""
	return String(UserSettings.get_value(UserSettings.LAST_SPACE, path))


## Desktop: one app per user. With a running one, hand it our link and quit.
## Only in exported builds (or with -- --single-instance), so editor runs and
## tests can start several.
static func hand_off_to_running_app(app: App) -> bool:
	var wanted := "--single-instance" in OS.get_cmdline_user_args() or OS.has_feature("template")
	if not app.args_override.is_empty() or not wanted or not SingleInstance.supported():
		return false
	app.instance = SingleInstance.new()
	app.add_child(app.instance)
	if app.instance.hand_off(app.arg("--url=")):
		app.get_tree().quit()
		return true
	app.instance.become_primary()
	app.window_state = WindowState.new()
	app.window_state.path = app.settings_path
	app.add_child(app.window_state)
	return false


## A start-up argument's value ("" when not given): from `override`
## (tests) or the command line, where a desktop deep link arrives as a plain
## argument (registered handler).
static func launch_arg(prefix: String, override: PackedStringArray) -> String:
	for a in (override if not override.is_empty() else OS.get_cmdline_user_args()):
		if a.begins_with(prefix):
			return a.trim_prefix(prefix)
	if prefix == "--url=" and override.is_empty():
		for a in OS.get_cmdline_args():
			if DeepLinks.is_deep_link(a):
				return a
	return ""


func open_address(url: String) -> void:
	if Router.open_uri(url):  # about:settings and friends
		return
	if app.creator and app.creator.server.open_invite(url):  # webspace://host/_invite/<code>
		return
	if visit and visit.open_link(url):  # webspace://host/_link/<code>
		return
	Router.close_pickers()  # the list it came from goes (device session 1)
	show_start(false)
	app.shell.show_address(url)
	_thumbnail_source = ""
	app.runtime.open(url)


## A link that asks something rather than opening a space.
static func _is_question(url: String) -> bool:
	return CreatorServers.is_invite(url) or not Handover.link_of(url).is_empty()


func open_file(path: String, title: String) -> void:
	Router.close_pickers()
	show_start(false)
	app.runtime.open_file(path, title)


## The bundled sample (BundledSample), which needs no network.
func open_sample() -> void:
	var path := BundledSample.scene_path()
	if path.is_empty():
		app.hud_controller.status("The sample is missing. Run: python tools/build.py assets")
		Snackbar.say("The sample space is missing from this build.")
		return
	open_file(path, BundledSample.title())


## Home: the current tab shows the start page; in a browser, the server's own
## page with its spaces.
func go_home() -> void:
	if WebPage.hosted():
		WebPage.leave_to_front()
		return
	app.tabs.go_home()


## A link from a second launch (SingleInstance): a new tab unless this one
## is on the start page.
func open_handed_link(address: String) -> void:
	DisplayServer.window_move_to_foreground()
	if address == "":
		return
	if app.runtime.current_url != "" or app.runtime.current_file != "":
		app.tabs.new_tab()
	open_address(address)


## Back with nothing open: back a space, else to the start page, else
## leave the app.
func back_without_overlays() -> void:
	var runtime: SpaceRuntime = app.runtime
	if not on_start and runtime.history and runtime.history.can_back():
		runtime.back()
	elif not on_start:
		# No history: one Back is easy to hit by accident (edge swipes while
		# walking), so the first one only warns.
		var now := Time.get_ticks_msec()
		if _back_armed_msec > 0 and now - _back_armed_msec <= BACK_AGAIN_MS:
			_back_armed_msec = 0
			go_home()
		else:
			_back_armed_msec = now
			Snackbar.say("Press Back again to leave", "", Callable(), BACK_AGAIN_MS / 1000.0, true)
	else:
		# Android apps go to the background on Back; desktops quit.
		Platform.move_to_background(get_tree())


## Shows or leaves the start page, and turns the world off or on with it.
func show_start(on: bool) -> void:
	var runtime: SpaceRuntime = app.runtime
	on_start = on
	var ready := runtime.state == SpaceRuntime.State.READY
	AppState.in_space = not on and ready
	get_viewport().disable_3d = on
	OS.low_processor_usage_mode = on
	app.avatar.visible = not on
	app.shell.bar.visible = not on
	app.hud_controller.apply_orientation()
	# Awake while in a space; the start page lets the screen sleep.
	Platform.keep_screen_on(not on)
	if app.quality:
		app.quality.active = not on and ready
	_back_armed_msec = 0
	if on:
		Ui.set_space_accent(Color(0, 0, 0, 0))  # the start page is the app's own look
		app.avatar.process_mode = Node.PROCESS_MODE_DISABLED
		curtain.close_now()
		Router.open(&"start")
		if not Platform.is_mobile():
			app.start_page.focus_first.call_deferred()
	else:
		Router.close(&"start")
	if app.hud:
		app.hud.in_space = false
		app.hud_controller.update_touch()


## Mobile data and a space over 20 MB: show its size and ask first. `metered`
## is for tests.
func confirm_large_download(url: String, title: String, bytes: int, metered := Platform.is_metered()) -> bool:
	if not metered or not bool(UserSettings.get_value(UserSettings.ASK_LARGE_DOWNLOADS, app.settings_path)):
		return true
	Router.open(&"download", {url = url, title = title, bytes = bytes})
	return await (Router.model(&"download") as DownloadModel).answered


func _on_download_declined(_url: String) -> void:
	if app.runtime.current_root:
		curtain.open()  # stay in the open space
	else:
		go_home()


func _on_runtime_state(s: SpaceRuntime.State) -> void:
	var runtime: SpaceRuntime = app.runtime
	if s != SpaceRuntime.State.ERROR:
		Router.close(&"error")  # the next try (or the old space) takes over
	# Leaving a space for another (Back, Forward, a portal): fade to the
	# start page colour, and back in when the new space is ready.
	if s == SpaceRuntime.State.RESOLVING and runtime.current_root and not curtain.is_closing():
		curtain.close()
	var exploring := s == SpaceRuntime.State.READY and not on_start
	# Chrome may fade only while exploring, never while loading or on errors.
	app.hud.in_space = exploring
	# The render scale learns only from frames in a space, never from a load.
	app.quality.active = exploring
	app.quality.reset_window()
	AppState.in_space = exploring
	if s == SpaceRuntime.State.READY:
		_apply_space_accent()


## Going through a portal to another space: its style picks the curtain.
func _on_portal_used(p: Portal) -> void:
	if p.style and not app.runtime.is_same_space(p.target):
		curtain.use(p.style.transition, p.style.color)


## The space's accent colour (manifest environment.accent) tints the UI
## while it is open; Ui checks contrast and the Space colours setting.
func _apply_space_accent() -> void:
	var hex := String(app.runtime.current_manifest.get("accent", ""))
	Ui.set_space_accent(Color.html(hex) if not on_start and Color.html_is_valid(hex) else Color(0, 0, 0, 0))


func _on_space_loaded(url: String, manifest: Dictionary, root: Node3D, spawn: Transform3D, info: SpaceInfo) -> void:
	var avatar: AvatarController = app.avatar
	print("webspace: space ready %s" % (url if url != "" else app.runtime.current_file))
	app.quality.apply_to_scene(root)
	if url == "":  # a local file: no manifest spawn, use the home default
		spawn = info.pick_spawn("", HOME_SPAWN)
	avatar.set_gravity(absf(float(manifest.get("gravity", -9.81))))
	avatar.teleport(spawn)
	avatar.process_mode = Node.PROCESS_MODE_INHERIT
	app.respawner.configure(info, spawn)
	app.hud_controller.status("%s · %s" % [manifest.get("title", ""), url if url != "" else "local file"])
	_reveal_world()
	if url != "":
		WebPage.show(url, String(manifest.get("title", "")))
		Places.record_visit(url, String(manifest.get("title", "")), _thumbnail_source,
			ViewThumbnails.wants(url, manifest))
		UserSettings.set_value(UserSettings.LAST_SPACE, url, app.settings_path)
	_thumbnail_source = ""


## The world fades up under the loading card once its first frame is drawn
## behind the curtain (shaders compiled, textures up), never on a frame that
## is still building.
func _reveal_world() -> void:
	var root := app.runtime.current_root as Node
	await RenderingServer.frame_post_draw
	if is_instance_valid(root) and root == app.runtime.current_root and not on_start:
		curtain.open()


