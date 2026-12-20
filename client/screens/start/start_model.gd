class_name StartModel
extends ScreenModel
## The start page's data and actions (plan M6.10; a Screen since S3):
## bookmarks and the last RECENT spaces as rows ready to show, and what the
## page asks for. Main does the opening (open_requested and friends). Reads
## Services.places, so tests can give it a fake.

signal open_requested(address: String)
signal sample_requested
signal history_requested
signal settings_requested
## See all on the "Spaces on <host>" row (v0.4.0 R.29).
signal spaces_requested(origin: String)

## Recent spaces shown as cards.
const RECENT := 12
## Longest name (SettingsSchema's display name max_length).
const WELCOME_NAME_CHARS := 32

var _places: Object


func _init() -> void:
	Services.provided.connect(_on_provided)
	_watch()


## [{address, title, tint}], in the order they were added.
func bookmarks() -> Array:
	var places := Services.places
	if places == null:
		return []
	var out := []
	for b: Dictionary in places.bookmarks():
		out.append({address = b.address, title = b.title if b.title != "" else Places.host_of(b.address),
			host = Places.host_of(b.address), tint = Places.tint(b.address)})
	return out


## [{address, title, subtitle, when, tint, thumbnail}], latest first.
func recent() -> Array:
	var places := Services.places
	if places == null:
		return []
	var out := []
	for e: Dictionary in places.history(RECENT):
		out.append(card(e))
	return out


## A history entry ({address, title, last_visit, thumbnail}) as a card row.
static func card(e: Dictionary) -> Dictionary:
	var host := Places.host_of(e.address)
	return {address = e.address, title = e.title if e.title != "" else host,
		subtitle = host, when = Places.when_short(e.last_visit), tint = Places.tint(e.address),
		thumbnail = e.get("thumbnail", "")}


## Calls `done(texture)` with a card's picture, decoded on a worker thread.
func load_thumbnail(path: String, done: Callable) -> void:
	var places := Services.places
	if places:
		places.load_thumbnail(path, done)
	else:
		done.call(null)


func open(address: String) -> bool:
	address = address.strip_edges()
	if address == "":
		return false
	open_requested.emit(address)
	return true


## The bundled sample's name for its card ("Plaza").
func sample_title() -> String:
	return BundledSample.title()


func open_sample() -> void:
	sample_requested.emit()


## The server of the last space visited from one ("https://host"), or ""
## (only files and the sample so far): the start page lists its spaces.
func server_origin() -> String:
	var places := Services.places
	if places == null:
		return ""
	for e: Dictionary in places.history(RECENT):
		var origin := ServerSpaces.origin_of(e.address)
		if origin != "":
			return origin
	return ""


func open_spaces(origin: String) -> void:
	spaces_requested.emit(origin)


func open_history() -> void:
	history_requested.emit()


func open_settings() -> void:
	settings_requested.emit()


func rename_bookmark(address: String, title: String) -> void:
	title = title.strip_edges()
	var places := Services.places
	if places and title != "":
		places.rename_bookmark(address, title)


func remove_bookmark(address: String) -> void:
	var places := Services.places
	if places:
		places.remove_bookmark(address)


## Puts a removed bookmark back (the snackbar's Undo).
func restore_bookmark(address: String, title: String) -> void:
	var places := Services.places
	if places and not places.is_bookmarked(address):
		places.toggle_bookmark(address, title)


func remove_history(address: String) -> void:
	var places := Services.places
	if places:
		places.remove_history(address)


## The welcome card on first launch (v0.3 M15.14): {name, avatar,
## avatars [{id, name, portrait}]} with the built-in avatars, or {} once it
## was answered.
func welcome() -> Dictionary:
	if bool(Settings.get_value(UserSettings.WELCOMED)):
		return {}
	var avatars: Array[Dictionary] = []
	for n: StringName in AvatarCatalog.names():
		avatars.append({id = n, name = String(n).capitalize(), portrait = AvatarCatalog.portrait(n)})
	var shown := String(Settings.get_value(UserSettings.DISPLAY_NAME))
	return {
		name = "" if shown == UserSettings.DEFAULTS[UserSettings.DISPLAY_NAME] else shown,
		avatar = StringName(Settings.get_value(UserSettings.AVATAR)),
		avatars = avatars,
	}


## Keeps the name (when one was typed) and avatar; the card goes.
func finish_welcome(display_name: String, avatar: StringName) -> void:
	display_name = display_name.strip_edges()
	if display_name != "":
		Settings.set_value(UserSettings.DISPLAY_NAME, display_name.left(WELCOME_NAME_CHARS))
	if avatar != &"":
		Settings.set_value(UserSettings.AVATAR, String(avatar))
	skip_welcome()


## The card goes without changes (Settings > You has both).
func skip_welcome() -> void:
	Settings.set_value(UserSettings.WELCOMED, true)
	notify_changed()


func suggest(text: String, limit: int) -> Array:
	return AddressModel.suggest(text, limit)


func _on_provided(service: StringName) -> void:
	if service == Services.PLACES:
		_watch()
		notify_changed()


## Follows the places service, including a swap for a fake.
func _watch() -> void:
	if _places and is_instance_valid(_places) and _places.changed.is_connected(notify_changed):
		_places.changed.disconnect(notify_changed)
	_places = Services.places
	if _places:
		_places.changed.connect(notify_changed)
