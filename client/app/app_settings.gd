class_name AppSettings
extends Node
## Binds the settings the app owns (UI structure plan, S4; was main.gd).
## Each part of the app applies its own settings with Settings.on next to
## the code that uses them; this only opens the store and binds the kit's
## and the ones nobody else owns. A child of the app, so its handlers go
## when the app does (Settings drops handlers of freed objects).

var app: App


func _init(owner_app: App) -> void:
	app = owner_app
	name = "AppSettings"


## Opens the app's settings file and binds the app-wide settings.
func bind() -> void:
	Services.provide(Services.RUNTIME, app.runtime)
	Services.provide(Services.PRESENCE, app.presence)
	Services.provide(Services.IDENTITY, app.presence.identity)
	Settings.open(app.settings_path)
	Settings.on(UserSettings.UI_SCALE, func(v: Variant) -> void: Ui.set_ui_scale(float(v)))
	Settings.on(UserSettings.THEME, func(v: Variant) -> void: Ui.set_scheme(scheme(String(v), Settings.path)))
	Settings.on(UserSettings.REDUCE_MOTION, func(v: Variant) -> void: Motion.refresh_reduce_motion(String(v)))
	Settings.on(UserSettings.SPACE_COLORS, func(v: Variant) -> void: Ui.set_space_colors(bool(v)))
	Settings.on(UserSettings.HAPTICS, func(v: Variant) -> void: Haptics.enabled = bool(v))
	Settings.on(UserSettings.DISPLAY_NAME, func(v: Variant) -> void:
		if app.arg("--name=") == "":
			app.presence.display_name = String(v))
	Settings.on(UserSettings.AVATAR, _apply_avatar)
	Settings.on(UserSettings.CAMERA_FOLLOWS, func(v: Variant) -> void:
		app.hud_controller.camera_follows = bool(v)
		app.hud_controller.update_camera_follow())
	for part: Object in [app.quality, app.space_look, app.overlay, app.avatar.input, app.shell.portal_card, app.presence, app.mouse_look, app.chat]:
		part.bind_settings()
	var crashes := app.get_tree().root.get_node_or_null(^"CrashReports") as CrashReporter
	if crashes:
		crashes.bind_settings()


## The colour scheme for Settings > Theme `id`. Until a theme is picked, the
## OS's high-contrast preference wins (K3).
static func scheme(id: String, path := UserSettings.PATH) -> UiTokens.Scheme:
	if not UserSettings.is_set(UserSettings.THEME, path) and Platform.increase_contrast():
		return UiTokens.Scheme.HIGH_CONTRAST
	return UiTokens.scheme_from_id(id)


func _apply_avatar(value: Variant) -> void:
	if app.arg("--avatar=") == "" and AvatarCatalog.MODELS.has(StringName(value)):
		app.presence.avatar_url = "builtin:" + String(value)
		var model := AvatarCatalog.scene(StringName(value))
		if model:
			app.avatar.set_model(model)
