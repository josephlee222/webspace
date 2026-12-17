class_name SettingsModel
extends ScreenModel
## Settings' data and actions (UI structure plan, S2): values through the
## Settings store, the rows from SettingsSchema, and storage, history and
## identity counts from Services (main provides the runtime and identity).


## The setting's current value.
func value(key: String) -> Variant:
	return Settings.get_value(key)


## Saves and applies a change at once.
func save(key: String, v: Variant) -> void:
	if v != value(key):
		Settings.set_value(key, v)


func default_of(key: String) -> Variant:
	return UserSettings.DEFAULTS.get(key)


func sections() -> Array:
	return SettingsSchema.section_titles()


func icon(section: String) -> StringName:
	for s: Dictionary in SettingsSchema.SECTIONS:
		if s.title == section:
			return s.icon
	return &""


## Settings opened from a space on a phone held sideways are a sheet on
## the right (v0.2 M7.18, review M10), so the world stays in view; else
## a full page.
func as_side_sheet(window: Vector2) -> bool:
	return AppState.in_space and AppState.compact and window.x > window.y


## The rows of `section` for this device.
func rows(section: String) -> Array[Dictionary]:
	return SettingsSchema.rows(section, Platform.is_mobile() or DisplayServer.is_touchscreen_available(),
		not Platform.is_mobile())


## Values and labels for a CHOICE row: [values, labels, labels_are_data].
## Avatar names come from the avatar files (data); schema labels are text.
func choices(entry: Dictionary) -> Array:
	if entry.get("options") == &"avatars":
		var values := []
		var labels := PackedStringArray()
		for a: Dictionary in avatars():
			values.append(String(a.id))
			labels.append(a.name)
		return [values, labels, true]
	return [Array(entry.values), PackedStringArray(entry.labels), false]


## [{id, name, portrait, imported}] for the avatar grid: the built-in ones,
## then the imported ones (v0.2 M9.5), newest first. Names are data.
func avatars() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for n: StringName in AvatarCatalog.names():
		out.append({id = n, name = String(n).capitalize(), portrait = AvatarCatalog.portrait(n), imported = false})
	for id in AvatarLibrary.ids():
		out.append({id = StringName(AvatarLibrary.setting_of(id)), name = AvatarLibrary.title(id),
			portrait = AvatarLibrary.portrait(id), imported = true})
	return out


## Picks a file and imports it as an avatar (the import page opens).
func import_avatar() -> void:
	Router.open(&"avatar_import", {pick = true})


## The import page for the imported avatar `setting` ("custom:<id>").
func open_avatar(setting: String) -> void:
	if AvatarLibrary.is_custom(setting):
		Router.open(&"avatar_import", {id = AvatarLibrary.id_of(setting)})


func cache_bytes() -> int:
	var runtime := Services.find(Services.RUNTIME)
	return runtime.cache_bytes() if runtime else 0


## Clears downloaded spaces; `done` runs when it has.
func clear_cache(done: Callable) -> bool:
	var runtime := Services.find(Services.RUNTIME)
	if runtime == null:
		return false
	runtime.clear_cache(func() -> void:
		done.call()
		notify_changed())
	return true


func history_count() -> int:
	var places := Services.places
	return places.history_count() if places else 0


func clear_history() -> void:
	var places := Services.places
	if places:
		places.clear_history()
	notify_changed()


func identity_count() -> int:
	var identity := Services.find(Services.IDENTITY)
	return identity.origins().size() if identity else 0


func version_text() -> String:
	var version := str(ProjectSettings.get_setting("application/config/version", ""))
	return tr("Version %s · Godot %s") % [version if version != "" else "dev", Engine.get_version_info().string]
