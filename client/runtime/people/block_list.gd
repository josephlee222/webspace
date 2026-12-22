class_name BlockList
extends RefCounted
## People you blocked, per server: their avatar and chat are hidden on this
## device. Kept by origin and public key, which is stable on that server, so a
## block survives their name changes and your restarts. Settings > Identity
## lists them with Unblock.

signal changed

const DEFAULT_PATH := "user://people/blocked.cfg"
## Most blocks kept per server; the oldest go first.
const MAX_PER_SERVER := 500

var path := DEFAULT_PATH
var _blocked: Dictionary = {}  # origin -> {key: {name, at}}
var _loaded := false


func _init(file_path := DEFAULT_PATH) -> void:
	path = file_path


func is_blocked(origin: String, key: String) -> bool:
	_load()
	return key != "" and _blocked.get(origin, {}).has(key)


## The keys blocked on `origin`.
func keys_of(origin: String) -> PackedStringArray:
	_load()
	return PackedStringArray(_blocked.get(origin, {}).keys())


## Blocks (or unblocks) `key` on `origin`; `display_name` is what the list
## in Settings shows.
func set_blocked(origin: String, key: String, display_name: String, on: bool) -> void:
	if origin == "" or key == "":
		return
	_load()
	var people: Dictionary = _blocked.get(origin, {})
	if on == people.has(key):
		return
	if on:
		people[key] = {name = display_name, at = int(Time.get_unix_time_from_system())}
		while people.size() > MAX_PER_SERVER:
			people.erase(_oldest(people))
		_blocked[origin] = people
	else:
		people.erase(key)
		if people.is_empty():
			_blocked.erase(origin)
	_save()
	changed.emit()


## Nobody is blocked any more, on any server.
func forget_all() -> void:
	_loaded = true
	_blocked.clear()
	_save()
	changed.emit()


## Everyone blocked, newest first: [{origin, host, key, name, at}].
func all() -> Array[Dictionary]:
	_load()
	var out: Array[Dictionary] = []
	for origin: String in _blocked:
		for key: String in _blocked[origin]:
			var e: Dictionary = _blocked[origin][key]
			out.append({origin = origin, host = origin.get_slice("://", 1), key = key, name = str(e.get("name", "")),
				at = int(e.get("at", 0))})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.at > b.at)
	return out


static func _oldest(people: Dictionary) -> String:
	var oldest := ""
	var at := 9223372036854775807
	for k: String in people:
		var t := int(people[k].get("at", 0))
		if t < at:
			at = t
			oldest = k
	return oldest


func _load() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	for origin in cfg.get_sections():
		var people := {}
		for key in cfg.get_section_keys(origin):
			var e: Variant = cfg.get_value(origin, key)
			if e is Dictionary:
				people[key] = e
		if not people.is_empty():
			_blocked[origin] = people


func _save() -> void:
	var cfg := ConfigFile.new()
	for origin: String in _blocked:
		for key: String in _blocked[origin]:
			cfg.set_value(origin, key, _blocked[origin][key])
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if cfg.save(path) != OK:
		push_error("BlockList: cannot write %s" % path)
