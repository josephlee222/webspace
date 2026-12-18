class_name HistoryModel
extends ScreenModel
## History's data (UI structure plan, S1; plan M6.1): the visits matching
## the search, as rows ready to show, and the actions on them. Reads
## Services.places, so tests can give it a fake.

signal open_requested(address: String)

## Most visits listed (ListView builds them a page at a time).
const LIMIT := 500

var query := "":
	set(value):
		value = value.strip_edges()
		if value != query:
			query = value
			notify_changed()

var _places: Object


func _init() -> void:
	Services.provided.connect(_on_provided)
	_watch()


## The day groups, as day_index() numbers them.
const DAYS := ["Today", "Yesterday", "Earlier"]


## [{address, title, subtitle, day, thumb_path}] matching the query,
## latest first. `day` is the group header (Today, Yesterday, Earlier).
func items() -> Array:
	var places := _get_places()
	if places == null:
		return []
	var found: Array = places.search_history(query, LIMIT) if query != "" else places.history(LIMIT)
	var out := []
	out.resize(found.size())
	for i in found.size():
		var e: Dictionary = found[i]
		var host := Places.host_of(e.address)
		out[i] = {address = e.address, title = e.title if e.title != "" else host,
			host = host, subtitle = "%s · %s" % [host, Places.when(e.last_visit)],
			day = tr(DAYS[Places.day_index(e.last_visit)]),
			thumb_path = places.thumbnail_path(e.address) if places.has_method(&"thumbnail_path") else ""}
	return out


## True when there is any history at all (not just matching the query).
func has_any() -> bool:
	var places := _get_places()
	return places != null and not places.history(1).is_empty()


## Loads a row's picture off the main thread (Places.load_thumbnail).
func load_thumb(path: String, done: Callable) -> void:
	var places := _get_places()
	if places and places.has_method(&"load_thumbnail"):
		places.load_thumbnail(path, done)
	else:
		done.call(null)


func remove(address: String) -> void:
	var places := _get_places()
	if places:
		places.remove_history(address)


func clear() -> void:
	var places := _get_places()
	if places:
		places.clear_history()


func open(address: String) -> void:
	open_requested.emit(address)


func _get_places() -> Object:
	return Services.places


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
