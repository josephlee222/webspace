class_name SettingsModel
extends ScreenModel
## Settings' data and actions: values through the Settings store, the rows from
## SettingsSchema, and storage, history and identity counts from Services (main
## provides the runtime and identity).


## In a browser, the person wants it to forget them (AppVisit does it).
signal left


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


## Settings opened from a space on a phone held sideways are a sheet on the
## right, so the world stays in view; else a full page.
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
## then the imported ones, newest first. Names are data.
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


## Settings > Identity: {tag ("" when each server has its own), made (a
## date), backed_up ("", "phrase", "file"), servers [{origin, host, tag}]};
## {} without the identity service.
func identity() -> Dictionary:
	var store := Services.find(Services.IDENTITY) as IdentityStore
	if store == null:
		return {}
	if not store.changed.is_connected(notify_changed):
		store.changed.connect(notify_changed)  # a backup, restore or forget elsewhere
	var servers: Array[Dictionary] = []
	for o: String in store.origins():
		servers.append({origin = o, host = o.get_slice("://", 1), tag = store.own_tag(o)})
	var made := store.created()
	return {
		tag = "" if store.separate else store.own_tag(IdentityStore.SHARED),
		made = Time.get_date_string_from_unix_time(made) if made > 0 else "",
		backed_up = store.backed_up(),
		locked_out = store.locked_out,
		not_kept = WebStorage.blocked(),
		servers = servers,
		# In a browser: the server whose page this is, and whether the app gave
		# it who to be (Handover).
		page = WebPage.origin().get_slice("://", 1),
		page_tag = store.own_tag(WebPage.origin()) if WebPage.hosted() else "",
		adopted = WebPage.hosted() and store.is_adopted(WebPage.origin()),
	}


## People you blocked, newest first: [{origin, host, key, tag, name, at}]; []
## without presence.
func blocked() -> Array[Dictionary]:
	var blocks := _blocks()
	if blocks == null:
		return []
	if not blocks.changed.is_connected(notify_changed):
		blocks.changed.connect(notify_changed)
	var out := blocks.all()
	for p: Dictionary in out:
		p.tag = PersonNames.key_tag(p.key)
	return out


func unblock(origin: String, key: String) -> void:
	var blocks := _blocks()
	if blocks:
		blocks.set_blocked(origin, key, "", false)


func _blocks() -> BlockList:
	var presence := Services.find(Services.PRESENCE)
	return presence.people.blocks if presence else null


func forget(origin: String) -> void:
	var store := Services.find(Services.IDENTITY) as IdentityStore
	if store:
		store.forget(origin)
	notify_changed()


## In a browser: the code with which the app makes it the same person.
func open_app_code() -> void:
	Router.open(&"app_code")


func open_backup() -> void:
	Router.open(&"identity")


func open_restore() -> void:
	Router.open(&"identity", {restore = true})


func version_text() -> String:
	var version := str(ProjectSettings.get_setting("application/config/version", ""))
	return tr("Version %s · Godot %s") % [version if version != "" else "dev", Engine.get_version_info().string]
