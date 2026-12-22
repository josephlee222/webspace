class_name Platform
extends RefCounted
## Per-OS paths and facts. Everything OS-specific in GDScript goes here
## (CLAUDE.md rule 6), so the rest of the client never branches on OS.


## Folder for the content-addressed asset cache. The OS may clear it under
## storage pressure on Android and iOS, which is fine for a cache.
## Windows: %LOCALAPPDATA%\Webspace\cache\assets, Android: the app's cache
## dir, iOS: Library/Caches.
static func asset_cache_dir() -> String:
	var base := OS.get_cache_dir()
	if OS.has_feature("android") or OS.has_feature("ios"):
		return base.path_join("assets")  # already app-private
	return base.path_join("Webspace").path_join("assets")


## Cache size cap in MiB: mobile storage is tighter than desktop. In a browser
## the cache is in memory, and the browser's own cache keeps the downloads.
static func asset_cache_cap_mb() -> int:
	if OS.has_feature("web"):
		return 128
	return 1024 if is_mobile() else 2048


## A phone or tablet: the app, or a browser there.
static func is_mobile() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")


## Whether a run says when it ends. A closed browser tab just stops, which is
## no crash.
static func ends_cleanly() -> bool:
	return not OS.has_feature("web")


## Whether the app closes itself, as desktop apps do; phones and browsers
## close theirs.
static func can_quit() -> bool:
	return not is_mobile() and not OS.has_feature("web")


## Cmd and Option instead of Ctrl and Alt.
static func has_mac_keys() -> bool:
	return OS.has_feature("macos") or OS.has_feature("web_macos")


## A request node that never holds up a frame: on its own thread, except in
## a browser, which runs requests outside the app anyway.
static func http_request(timeout_s: float) -> HTTPRequest:
	var req := HTTPRequest.new()
	req.use_threads = not OS.has_feature("web")
	req.timeout = timeout_s
	return req


## Desktop screens narrower than this (dp) are laptop-sized (text read small at
## 1280x720 on a laptop).
const LAPTOP_SCREEN_DP := 1600.0
## The Auto UI size there: one step up.
const LAPTOP_UI_STEP := 1.1


## How much Auto UI size grows on `screen` (-1: the window's): one step on
## a laptop-sized desktop screen, none elsewhere (phones and tablets size
## by their own density and text size).
static func auto_ui_step(screen := -1) -> float:
	if is_mobile() or DisplayServer.get_name() == "headless":
		return 1.0
	return ui_step_for(float(DisplayServer.screen_get_size(screen).x) / dp_scale(screen))


## The step for a desktop screen `width_dp` wide (0: unknown).
static func ui_step_for(width_dp: float) -> float:
	return LAPTOP_UI_STEP if width_dp > 0.0 and width_dp < LAPTOP_SCREEN_DP else 1.0


## Physical pixels per dp on `screen` (-1: the window's screen), for UI size
## from screen density. dp follow each OS's own unit: Android's 160 dpi
## baseline, points on iOS and macOS, 96 dpi on Windows; elsewhere the
## desktop's scale factor. 1.0 where the OS reports nothing usable.
static func dp_scale(screen := -1) -> float:
	var s := 0.0
	if OS.has_feature("android"):
		s = DisplayServer.screen_get_dpi(screen) / 160.0
	elif OS.has_feature("ios") or OS.has_feature("macos"):
		s = DisplayServer.screen_get_scale(screen)
	elif OS.has_feature("windows"):
		s = DisplayServer.screen_get_dpi(screen) / 96.0
	else:
		s = DisplayServer.screen_get_scale(screen)
	return clampf(s, 0.75, 4.0) if s > 0.0 else 1.0


## Spaces run in landscape on phones; the start page and settings follow the
## device's rotation. No effect on desktop.
static func lock_landscape(on: bool) -> void:
	if not is_mobile():
		return
	DisplayServer.screen_set_orientation(
		DisplayServer.SCREEN_SENSOR_LANDSCAPE if on else DisplayServer.SCREEN_SENSOR
	)


## Sends the app to the background, as Back on a home screen does on Android:
## the next open is a warm start. Quits elsewhere.
static func move_to_background(tree: SceneTree) -> void:
	var activity := _android_activity()
	if activity:
		_on_ui_thread(func() -> void: activity.moveTaskToBack(true))
	else:
		tree.quit()


## Android 10+: screen-pixel rects where the edge Back swipe is turned off, so
## a thumb near the edge moves the stick instead of leaving. Android allows at
## most 200 dp per edge. Empty clears. No-op elsewhere.
static func set_gesture_exclusion(rects: Array[Rect2i]) -> void:
	var activity := _android_activity()
	if activity == null:
		return
	var list_class: Object = JavaClassWrapper.wrap("java.util.ArrayList")
	var rect_class: Object = JavaClassWrapper.wrap("android.graphics.Rect")
	if list_class == null or rect_class == null:
		return
	var list: Object = list_class.ArrayList()
	for r in rects:
		list.add(rect_class.Rect(r.position.x, r.position.y, r.end.x, r.end.y))
	_on_ui_thread(func() -> void:
		var view: Object = activity.getWindow().getDecorView()
		if view:
			view.setSystemGestureExclusionRects(list))


## The OS battery saver is on (Android PowerManager.isPowerSaveMode). False
## where unknown.
static func power_save() -> bool:
	var activity := _android_activity()
	if activity == null:
		return false
	var pm: Object = activity.getSystemService("power")
	return pm != null and bool(pm.isPowerSaveMode())


## Opens the system share sheet with `text` (Android ACTION_SEND through
## Intent.parseUri, which needs no Java constructor). Returns false where
## there is no share sheet (desktop, iOS for now): callers copy instead. In a
## browser, the browser's own.
static func share_text(text: String, subject := "") -> bool:
	if OS.has_feature("web"):
		return WebPage.share(text, subject)
	var activity := _android_activity()
	if activity == null:
		return false
	var uri: Object = JavaClassWrapper.wrap("android.net.Uri")
	var intents: Object = JavaClassWrapper.wrap("android.content.Intent")
	if uri == null or intents == null:
		return false
	var spec := "intent:#Intent;action=android.intent.action.SEND;type=text/plain;S.android.intent.extra.TEXT=%s;" % uri.encode(text)
	if subject != "":
		spec += "S.android.intent.extra.SUBJECT=%s;" % uri.encode(subject)
	var send: Object = intents.parseUri(spec + "end", 0)
	if send == null:
		return false
	var chooser: Object = intents.createChooser(send, "Share space")
	_on_ui_thread(func() -> void: activity.startActivity(chooser))
	return true


## The active network is metered (mobile data, a hotspot): Android
## ConnectivityManager.isActiveNetworkMetered. False where unknown (iOS,
## desktop), so nothing is asked there.
static func is_metered() -> bool:
	var activity := _android_activity()
	if activity == null:
		return false
	var cm: Object = activity.getSystemService("connectivity")
	return cm != null and bool(cm.isActiveNetworkMetered())


## Milliseconds since the process started. Android counts from the
## process start (android.os.Process), so JVM and engine start-up are
## included, as Android vitals count them; elsewhere from engine start.
static func uptime_ms() -> int:
	if _android_activity() != null:
		var proc: Object = JavaClassWrapper.wrap("android.os.Process")
		var clock: Object = JavaClassWrapper.wrap("android.os.SystemClock")
		if proc and clock:
			return int(clock.elapsedRealtime()) - int(proc.getStartElapsedRealtime())
	return Time.get_ticks_msec()


## Keeps the screen awake (in a space) or lets it sleep.
static func keep_screen_on(on: bool) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.screen_set_keep_on(on)


static func _android_activity() -> Object:
	if not OS.has_feature("android") or not Engine.has_singleton("AndroidRuntime"):
		return null
	return Engine.get_singleton("AndroidRuntime").getActivity()


## Android views and the task stack belong to the UI thread.
static func _on_ui_thread(f: Callable) -> void:
	var runtime: Object = Engine.get_singleton("AndroidRuntime")
	var activity: Object = runtime.getActivity()
	activity.runOnUiThread(runtime.createRunnableFromGodotCallable(f))


## Height of the on-screen keyboard in screen pixels (0 when hidden).
static func keyboard_height() -> int:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		return 0  # desktop: asking would log an error
	return DisplayServer.virtual_keyboard_get_height()


## The OS asks for less motion: Android "Remove animations" (animator duration
## scale 0), iOS Reduce Motion, Windows "Animation effects" off. False where
## the OS has no such setting.
static func reduce_motion() -> bool:
	if OS.has_feature("android"):
		return _android_animator_scale() == 0.0
	if ClassDB.class_exists("DeviceAccessibility"):
		var v := int(ClassDB.class_call_static("DeviceAccessibility", "reduce_motion"))
		if v >= 0:
			return v == 1
	# macOS and Linux desktops: the engine reads it.
	return DisplayServer.get_name() != "headless" and DisplayServer.accessibility_should_reduce_animation() == 1


static func _android_animator_scale() -> float:
	if not Engine.has_singleton("AndroidRuntime"):
		return 1.0
	var activity: Object = Engine.get_singleton("AndroidRuntime").getActivity()
	var global: Object = JavaClassWrapper.wrap("android.provider.Settings$Global")
	if activity == null or global == null:
		return 1.0
	return float(global.getFloat(activity.getContentResolver(), "animator_duration_scale", 1.0))


## The OS text size as a multiplier (Android "Font size", iOS Dynamic Type
## through DeviceAccessibility where the app provides it); 1.0 elsewhere. The
## UI size follows it until the person picks one in Settings.
static func font_scale() -> float:
	var s := 1.0
	if OS.has_feature("android") and Engine.has_singleton("AndroidRuntime"):
		var activity: Object = Engine.get_singleton("AndroidRuntime").getActivity()
		var system: Object = JavaClassWrapper.wrap("android.provider.Settings$System")
		if activity and system:
			s = float(system.getFloat(activity.getContentResolver(), "font_scale", 1.0))
	elif ClassDB.class_exists("DeviceAccessibility") and ClassDB.class_has_method("DeviceAccessibility", "font_scale"):
		s = float(ClassDB.class_call_static("DeviceAccessibility", "font_scale"))
	return s if s > 0.0 else 1.0


## The OS asks for more contrast (Windows high contrast, iOS Increase Contrast,
## macOS Increase contrast, Android high-contrast text where the engine reports
## it). The theme starts in high contrast until the person picks one in
## Settings.
static func increase_contrast() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	return DisplayServer.accessibility_should_increase_contrast() == 1
