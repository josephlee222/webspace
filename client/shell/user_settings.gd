class_name UserSettings
extends RefCounted
## Engine settings the user can change, stored in user://settings.cfg.
##
## project.godot names that file in application/config/
## project_settings_override, so Godot reads it at start-up before the
## renderer starts. Engine settings take effect on the next launch; app settings under
## [webspace] are read by the app and apply live. The M6.2
## settings screen builds on this.

const PATH := "user://settings.cfg"
const TEXTURE_STREAMING := "rendering/textures/streaming/enabled"
## App settings (not engine settings) share the file under [webspace].
const UI_SCALE := "webspace/ui_scale"
const REDUCE_MOTION := "webspace/reduce_motion"


## Texture streaming (Godot 4.8, experimental, plan M5.7): loads only the mip
## levels the camera needs, within 256 MB on phones and 512 MB on desktop.
## Off by default.
static func texture_streaming() -> bool:
	return bool(_read(TEXTURE_STREAMING, false))


static func set_texture_streaming(on: bool, path := PATH) -> Error:
	return _write(TEXTURE_STREAMING, on, path)


## UI size, 0.8 to 1.5 (plan M6.18); applies live through Ui.set_ui_scale.
static func ui_scale(path := PATH) -> float:
	return float(_read(UI_SCALE, 1.0, path))


static func set_ui_scale(value: float, path := PATH) -> Error:
	return _write(UI_SCALE, value, path)


## Reduce motion: "on", "off", or "" to follow the OS setting (plan M6.15).
static func reduce_motion(path := PATH) -> String:
	return str(_read(REDUCE_MOTION, "", path))


static func set_reduce_motion(value: String, path := PATH) -> Error:
	return _write(REDUCE_MOTION, value, path)


static func _read(key: String, default: Variant, path := PATH) -> Variant:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return default
	return cfg.get_value(key.get_slice("/", 0), key.substr(key.find("/") + 1), default)


static func _write(key: String, value: Variant, path: String) -> Error:
	var cfg := ConfigFile.new()
	cfg.load(path)  # missing is fine: start a new file
	cfg.set_value(key.get_slice("/", 0), key.substr(key.find("/") + 1), value)
	return cfg.save(path)
