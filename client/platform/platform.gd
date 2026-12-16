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


## Cache size cap in MiB: mobile storage is tighter than desktop.
static func asset_cache_cap_mb() -> int:
	return 1024 if is_mobile() else 2048


static func is_mobile() -> bool:
	return OS.has_feature("mobile")


## Physical pixels per dp on `screen` (-1: the window's screen), for UI size
## from screen density (plan M6.11). dp follow each OS's own unit: Android's
## 160 dpi baseline, points on iOS and macOS, 96 dpi on Windows; elsewhere
## the desktop's scale factor. 1.0 where the OS reports nothing usable.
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


## Spaces run in landscape on phones (plan M6.11); the start page and
## settings follow the device's rotation. No effect on desktop.
static func lock_landscape(on: bool) -> void:
	if not is_mobile():
		return
	DisplayServer.screen_set_orientation(
		DisplayServer.SCREEN_SENSOR_LANDSCAPE if on else DisplayServer.SCREEN_SENSOR
	)


## Height of the on-screen keyboard in screen pixels (0 when hidden).
static func keyboard_height() -> int:
	return DisplayServer.virtual_keyboard_get_height()


## The OS asks for less motion: Android "Remove animations" (animator
## duration scale 0), iOS Reduce Motion, Windows "Animation effects" off
## (plan M6.15). False where the OS has no such setting.
static func reduce_motion() -> bool:
	if OS.has_feature("android"):
		return _android_animator_scale() == 0.0
	if ClassDB.class_exists("DeviceAccessibility"):
		return int(ClassDB.class_call_static("DeviceAccessibility", "reduce_motion")) == 1
	return false


static func _android_animator_scale() -> float:
	if not Engine.has_singleton("AndroidRuntime"):
		return 1.0
	var activity: Object = Engine.get_singleton("AndroidRuntime").getActivity()
	var global: Object = JavaClassWrapper.wrap("android.provider.Settings$Global")
	if activity == null or global == null:
		return 1.0
	return float(global.getFloat(activity.getContentResolver(), "animator_duration_scale", 1.0))
