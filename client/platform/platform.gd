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
