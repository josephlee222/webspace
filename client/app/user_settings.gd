class_name UserSettings
extends RefCounted
## Engine settings the user can change, stored in user://settings.cfg.
##
## project.godot names that file in application/config/
## project_settings_override, so Godot reads it at start-up before the
## renderer starts. Engine settings take effect on the next launch; app settings under
## [webspace] are read by the app and apply live (the Settings autoload
## writes them and runs their handlers).
##
## To add a setting: a key constant here, an entry in SettingsSchema
## (default, section, row), and `Settings.on(key, ...)` in the code that
## uses it (docs/ui-screens.md, Settings).

const PATH := "user://settings.cfg"
const TEXTURE_STREAMING := "rendering/textures/streaming/enabled"
## App settings (not engine settings) share the file under [webspace].
const UI_SCALE := "webspace/ui_scale"
const REDUCE_MOTION := "webspace/reduce_motion"
const DISPLAY_NAME := "webspace/display_name"
const AVATAR := "webspace/avatar"
const SHOW_CUSTOM_AVATARS := "webspace/show_custom_avatars"
## "auto", "low", "medium", "high" (QualityManager.tier_named).
const GRAPHICS := "webspace/graphics"
## Highest 3D render scale, 0.5 to 1.0.
const RENDER_SCALE := "webspace/render_scale"
const SHOW_FPS := "webspace/show_fps"
## Frame-rate cap: "auto" (60 on phones, none on desktop), "30", "60", "max".
const FRAME_RATE := "webspace/frame_rate"
## Look speed multiplier, 0.25 to 2.0.
const LOOK_SPEED := "webspace/look_speed"
const INVERT_LOOK := "webspace/invert_look"
## Touch stick and gamepad: the camera swings behind the avatar while walking.
const CAMERA_FOLLOWS := "webspace/camera_follows"
## Seconds the portal card counts down, 0 (instant) to 3.
const PORTAL_DELAY := "webspace/portal_delay"
## "start" (the start page) or "last" (the last space).
const OPEN_AT_LAUNCH := "webspace/open_at_launch"
const LAST_SPACE := "webspace/last_space"
const SEPARATE_IDENTITY := "webspace/separate_identity"
## Desktop: a click on the world captures the mouse for looking.
const CLICK_TO_LOOK := "webspace/click_to_look"
## Colour scheme: "dark", "light" or "high_contrast" (UiTokens.SCHEME_IDS).
const THEME := "webspace/theme"
## Let a space tint buttons and links with its accent colour.
const SPACE_COLORS := "webspace/space_colors"
## Release builds: the full debug panel (debug builds always have it).
const DEV_TOOLS := "webspace/dev_tools"
## Send crash reports (CrashReporter) to CRASH_SERVER, a server of the
## user's own; off by default.
const CRASH_REPORTS := "webspace/crash_reports"
## Ask before a space over 20 MB downloads on mobile data (review U8).
const ASK_LARGE_DOWNLOADS := "webspace/ask_large_downloads"
## Light vibrations on presses (phones).
const HAPTICS := "webspace/haptics"
const CRASH_SERVER := "webspace/crash_server"
## Chat lines over the world: "all", "mentions" or "off" (ChatModel.OVERLAY_*).
const CHAT_OVERLAY := "webspace/chat_overlay"
## NPCs' lines in the chat too, not only in their bubbles (v0.3 M17.10).
const NPC_CHAT := "webspace/npc_chat"
const ANIMATED_SKY := "webspace/animated_sky"
## Settings > Sound (v0.3 M13.19): bus volumes 0..1 (Sfx) and silence while
## the app is in the background.
const SOUND_MASTER := "webspace/sound_master"
const SOUND_SPACE := "webspace/sound_space"
const SOUND_INTERFACE := "webspace/sound_interface"
const MUTE_IN_BACKGROUND := "webspace/mute_in_background"
## The start page's welcome card was answered (Done or Skip, v0.3 M15.14).
const WELCOMED := "webspace/welcomed"
## The one-time "back up your identity" nudge was shown (M15.14).
const BACKUP_NUDGED := "webspace/backup_nudged"

## Key -> default, from SettingsSchema (one place for defaults).
# gdlint:ignore = class-variable-name
static var DEFAULTS: Dictionary = SettingsSchema.defaults()


## An app setting (a key above), or its default.
static func get_value(key: String, path := PATH) -> Variant:
	var v: Variant = _read(key, DEFAULTS.get(key), path)
	var d: Variant = DEFAULTS.get(key)
	if d != null and typeof(v) != typeof(d):
		# A hand-edited file with the wrong type: convert, or fall back.
		v = type_convert(v, typeof(d)) if typeof(d) in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL] and typeof(v) in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL] else d
	return v


static func set_value(key: String, value: Variant, path := PATH) -> Error:
	return _write(key, value, path)


## Texture streaming (Godot 4.8, experimental, plan M5.7): loads only the mip
## levels the camera needs, within 256 MB on phones and 512 MB on desktop.
## Off by default.
static func texture_streaming() -> bool:
	return bool(_read(TEXTURE_STREAMING, false))


static func set_texture_streaming(on: bool, path := PATH) -> Error:
	return _write(TEXTURE_STREAMING, on, path)


## UI size, 0.8 to 1.5 (plan M6.18); applies live through Ui.set_ui_scale.
## The UI size: the person's choice, else Auto: the OS text size (K3), one
## step up on a laptop-sized screen (Platform.auto_ui_step, v0.4.0 R.23),
## within Ui's 0.8x to 1.5x.
static func ui_scale(path := PATH) -> float:
	var v: Variant = _read(UI_SCALE, null, path)
	if v == null:
		return auto_ui_scale(Platform.font_scale(), Platform.auto_ui_step())
	return float(v)


## Auto UI size from the OS text size and the screen's step.
static func auto_ui_scale(font_scale: float, step: float) -> float:
	return clampf(snappedf(font_scale * step, 0.05), 0.8, 1.5)


## True once `key` is saved (the person chose it), false while its default
## (or the OS's preference) applies.
static func is_set(key: String, path := PATH) -> bool:
	return _read(key, null, path) != null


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
	var section := key.get_slice("/", 0)
	var name := key.substr(key.find("/") + 1)
	if not cfg.has_section_key(section, name):
		return default
	return cfg.get_value(section, name, default)


static func _write(key: String, value: Variant, path: String) -> Error:
	var cfg := ConfigFile.new()
	cfg.load(path)  # missing is fine: start a new file
	cfg.set_value(key.get_slice("/", 0), key.substr(key.find("/") + 1), value)
	return cfg.save(path)
