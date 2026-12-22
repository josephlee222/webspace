class_name Newcomer
extends RefCounted
## Somebody who hasn't said who they are yet: the question a first start asks
## (the start page's welcome in the app, "Who is visiting?" in a browser).

const NAME_CHARS := 32


static func pending() -> bool:
	return not bool(Settings.get_value(UserSettings.WELCOMED))


## What to fill the fields with: {name ("" while it is the default), avatar,
## avatars [{id, name, portrait}]}, with the built-in avatars.
static func fields() -> Dictionary:
	var avatars: Array[Dictionary] = []
	for n: StringName in AvatarCatalog.names():
		avatars.append({id = n, name = String(n).capitalize(), portrait = AvatarCatalog.portrait(n)})
	var shown := String(Settings.get_value(UserSettings.DISPLAY_NAME))
	return {
		name = "" if shown == UserSettings.DEFAULTS[UserSettings.DISPLAY_NAME] else shown,
		avatar = StringName(Settings.get_value(UserSettings.AVATAR)),
		avatars = avatars,
	}


## Keeps the name (when there is one) and the avatar; the question is answered.
static func answer(display_name: String, avatar: StringName) -> void:
	display_name = display_name.strip_edges()
	if display_name != "":
		Settings.set_value(UserSettings.DISPLAY_NAME, display_name.left(NAME_CHARS))
	if avatar != &"":
		Settings.set_value(UserSettings.AVATAR, String(avatar))
	skip()


static func skip() -> void:
	Settings.set_value(UserSettings.WELCOMED, true)


## Asks again: the person left this browser.
static func forget() -> void:
	for key: String in [UserSettings.DISPLAY_NAME, UserSettings.AVATAR, UserSettings.WELCOMED]:
		Settings.set_value(key, UserSettings.DEFAULTS[key])
