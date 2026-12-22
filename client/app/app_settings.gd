class_name AppSettings
extends Node
## Binds the settings the app owns. Each part of the app applies its own
## settings with Settings.on next to the code that uses them; this only opens
## the store and binds the kit's and the ones nobody else owns. A child of the
## app, so its handlers go when the app does (Settings drops handlers of freed
## objects).

var app: App
## The avatar setting applied last (an imported one builds asynchronously).
var _avatar_wanted := ""

func _init(owner_app: App) -> void:
	app = owner_app
	name = "AppSettings"


## Opens the app's settings file and binds the app-wide settings.
func bind() -> void:
	Services.provide(Services.RUNTIME, app.runtime)
	Services.provide(Services.PRESENCE, app.presence)
	Services.provide(Services.IDENTITY, app.presence.identity)
	AppWebStorage.attach(app, app.runtime)
	app.add_child(AppBackupNudge.new(app.presence))  # the identity's one-time backup reminder
	AppTrace.attach(app)
	Settings.open(app.settings_path)
	Settings.on(self, UserSettings.UI_SCALE, func(v: Variant) -> void: Ui.set_ui_scale(float(v)))
	Settings.on(self, UserSettings.THEME, func(v: Variant) -> void: Ui.set_scheme(scheme(String(v), Settings.path)))
	Settings.on(self, UserSettings.REDUCE_MOTION, func(v: Variant) -> void: Motion.refresh_reduce_motion(String(v)))
	Settings.on(self, UserSettings.SPACE_COLORS, func(v: Variant) -> void: Ui.set_space_colors(bool(v)))
	Settings.on(self, UserSettings.HAPTICS, func(v: Variant) -> void: Haptics.enabled = bool(v))
	Settings.on(self, UserSettings.SOUND_MASTER, func(v: Variant) -> void: Sfx.set_volume(Sfx.MASTER, float(v)))
	Settings.on(self, UserSettings.SOUND_SPACE, func(v: Variant) -> void: Sfx.set_volume(Sfx.SPACE, float(v)))
	Settings.on(self, UserSettings.SOUND_INTERFACE, func(v: Variant) -> void: Sfx.set_volume(Sfx.INTERFACE, float(v)))
	Settings.on(self, UserSettings.MUTE_IN_BACKGROUND, func(v: Variant) -> void: Sfx.mute_in_background = bool(v))
	Settings.on(self, UserSettings.DISPLAY_NAME, func(v: Variant) -> void:
		if app.arg("--name=") == "":
			app.presence.display_name = String(v))
	Settings.on(self, UserSettings.AVATAR, _apply_avatar)
	Settings.on(self, UserSettings.CAMERA_FOLLOWS, func(v: Variant) -> void:
		app.hud_controller.camera_follows = bool(v)
		app.hud_controller.update_camera_follow())
	for part: Object in [app.quality, app.space_look, app.overlay, app.avatar.input, app.shell.portal_card, app.presence, app.mouse_look, app.chat]:
		part.bind_settings()
	var crashes := app.get_tree().root.get_node_or_null(^"CrashReports") as CrashReporter
	if crashes:
		crashes.bind_settings()


## The colour scheme for Settings > Theme `id`. Until a theme is picked, the
## OS's high-contrast preference wins.
static func scheme(id: String, path := UserSettings.PATH) -> UiTokens.Scheme:
	if not UserSettings.is_set(UserSettings.THEME, path) and Platform.increase_contrast():
		return UiTokens.Scheme.HIGH_CONTRAST
	return UiTokens.scheme_from_id(id)


func _apply_avatar(value: Variant) -> void:
	if app.arg("--avatar=") != "":
		return
	var setting := String(value)
	_avatar_wanted = setting
	if AvatarLibrary.is_custom(setting):
		var id := AvatarLibrary.id_of(setting)
		var scene := await AvatarLibrary.load_scene(id)
		if _avatar_wanted != setting:
			return  # another avatar was picked while this one built
		if scene and app.avatar.set_model(scene) == OK:
			# Shared with the room where its server shares avatars; the
			# default built-in avatar elsewhere.
			app.presence.set_avatar("builtin:" + String(AvatarCatalog.DEFAULT), id)
			return
		setting = String(AvatarCatalog.DEFAULT)  # gone or broken: wear the default
	if AvatarCatalog.MODELS.has(StringName(setting)):
		app.presence.set_avatar("builtin:" + setting)
		var model := AvatarCatalog.scene(StringName(setting))
		if model:
			app.avatar.set_model(model)
