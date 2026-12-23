class_name StartModel
extends ScreenModel
## The start page's data and actions: bookmarks and the last RECENT spaces as
## rows ready to show, and what the page asks for. Main does the opening
## (open_requested and friends). Reads Services.places, so tests can give it a
## fake.

signal open_requested(address: String)
signal sample_requested
signal history_requested
signal settings_requested
## See all on the "Spaces on <host>" row.
signal spaces_requested(origin: String)
## Open a project in the editor (Create, My spaces).
signal project_requested(id: String)
## Make a new space (the New space page).
signal new_space_requested

enum Section { PLACES, CREATE }

## Recent spaces shown as cards.
const RECENT := 12
## Longest name (SettingsSchema's display name max_length).

var _places: Object
## Places (bookmarks, recent) or Create (my spaces).
var section := Section.PLACES
## The spaces made in the app's editor (tests point it elsewhere).
var projects := CreatorProjects.new()
var _requests := {}
var _pictures := {}  # project id -> its own picture, or null
## A copy being kept as a template on a worker (-1 when none).
var _save_task := -1
var _saved := ""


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


## The welcome card on first launch: {name, avatar, avatars [{id, name,
## portrait}]} with the built-in avatars, or {} once it was answered.
func welcome() -> Dictionary:
	return Newcomer.fields() if Newcomer.pending() else {}


## Keeps the name (when one was typed) and avatar; the card goes.
func finish_welcome(display_name: String, avatar: StringName) -> void:
	Newcomer.answer(display_name, avatar)
	notify_changed()


## The card goes without changes (Settings > You has both).
func skip_welcome() -> void:
	Newcomer.skip()
	notify_changed()


func set_section(s: Section) -> void:
	section = s
	notify_changed()


## My spaces, last edited first: [{id, title, when, tint, picture (its own,
## its template's, or null), asks (people who ask to remix it)}].
func my_spaces() -> Array:
	var out := []
	for m: Dictionary in projects.list():
		out.append({id = m.id, title = m.title, tint = Places.tint(m.id), picture = _picture_of(m), asks = int(_requests.get(m.id, 0)),
			when = Places.when(int(m.changed))})  # "Just now", "5 min ago", "Yesterday"
	return out


## A remix keeps the picture of the space it came from.
func _picture_of(m: Dictionary) -> Texture2D:
	if not _pictures.has(m.id):
		_pictures[m.id] = projects.picture(m.id)
	return _pictures[m.id] if _pictures[m.id] else CreatorTemplates.picture(m.template)


## People asking to remix my spaces: project id -> how many.
func show_requests(counts: Dictionary) -> void:
	_requests = counts
	notify_changed()


func new_space() -> void:
	new_space_requested.emit()


## Keeps a copy of space `id` as a template called `title`, on a worker; New
## space lists it under My templates.
func save_template(id: String, title: String) -> void:
	if _save_task >= 0:
		return
	var templates := CreatorTemplates.new()
	_save_task = WorkerThreadPool.add_task(func() -> void: _saved = templates.save(projects, id, title), false,
		"Creator save template")
	_wait_save.call_deferred()


func _wait_save() -> void:
	while _save_task >= 0 and not WorkerThreadPool.is_task_completed(_save_task):
		await (Engine.get_main_loop() as SceneTree).process_frame
	if _save_task < 0:
		return
	Workers.wait(_save_task)
	_save_task = -1
	if _saved != "":
		Snackbar.say(tr("Saved to My templates"), tr("New space"), new_space)
	else:
		Snackbar.say(tr("Couldn't save the template: is the device's storage full?"))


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
