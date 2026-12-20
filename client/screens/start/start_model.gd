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
## Open a project in the editor (0.4.0 M23-B: Create, My spaces).
signal project_requested(id: String)

enum Section { PLACES, CREATE }

## Recent spaces shown as cards.
const RECENT := 12
## Longest name (SettingsSchema's display name max_length).
const WELCOME_NAME_CHARS := 32

var _places: Object
## Places (bookmarks, recent) or Create (my spaces).
var section := Section.PLACES
## The spaces made in the app's editor (tests point it elsewhere).
var projects := CreatorProjects.new()
## A New space being made on a worker (-1 when none).
var _create_task := -1
var _created := ""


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


func set_section(s: Section) -> void:
	section = s
	notify_changed()


## My spaces, last edited first: [{id, title, when, tint, picture (its
## template's, or null)}].
func my_spaces() -> Array:
	var out := []
	for m: Dictionary in projects.list():
		var path := "res://creator/thumbs/%s.png" % m.template
		out.append({id = m.id, title = m.title, tint = Places.tint(m.id),
			picture = load(path) if ResourceLoader.exists(path) else null,
			when = Places.when(int(m.changed))})  # "Just now", "5 min ago", "Yesterday"
	return out


## The New space sheet's templates: [{name, title, line, picture}].
static func templates() -> Array:
	var lines := {
		"lawn": ["Empty lawn", "32 m of grass"], "garden": ["Garden", "A pond, a stage and a tree"],
		"island": ["Island", "Sand, sea, a jetty"], "room": ["Indoor room", "Walls, floor, a door"],
	}
	var out := []
	for n: String in CreatorProjects.TEMPLATE_NAMES:
		var path := "res://creator/thumbs/%s.png" % n
		out.append({name = n, title = lines[n][0], line = lines[n][1],
			picture = load(path) if ResourceLoader.exists(path) else null})
	return out


## Makes a space from `template` on a worker, then asks to open it.
func create_space(title: String, template: String) -> void:
	if _create_task >= 0:
		return
	var t := title.strip_edges() if title.strip_edges() != "" else tr("My space")
	_create_task = WorkerThreadPool.add_task(func() -> void: _created = projects.create(t, template), false,
		"Creator new space")
	_wait_create.call_deferred()


func _wait_create() -> void:
	while _create_task >= 0 and not WorkerThreadPool.is_task_completed(_create_task):
		await (Engine.get_main_loop() as SceneTree).process_frame
	if _create_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_create_task)
	_create_task = -1
	notify_changed()
	if _created != "":
		project_requested.emit(_created)
	else:
		Snackbar.say(tr("Couldn't make the space: is the device's storage full?"))


func creating() -> bool:
	return _create_task >= 0


func open_project(id: String) -> void:
	project_requested.emit(id)


func rename_project(id: String, title: String) -> void:
	if projects.rename(id, title):
		notify_changed()


func remove_project(id: String) -> void:
	if projects.remove(id):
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
