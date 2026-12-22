extends Node
## The settings store, registered as the `Settings` autoload. Values live in
## the file at `path` (UserSettings); keys and defaults come from
## SettingsSchema.
##
## The code that uses a setting registers a handler next to itself:
##
##     Settings.on(self, UserSettings.LOOK_SPEED, func(v: Variant) -> void: look_scale = float(v))
##
## The handler runs at once with the current value and again on every change,
## and is dropped when its owner (the first argument) is freed. The owner is
## named because a lambda that uses nothing of `self` belongs to no object. A
## model (RefCounted) hands over a method, not a lambda: a lambda would keep it
## alive for good. A schema key the app applies live without a handler fails
## test_settings.gd.

signal changed(key: String, value: Variant)

var path := UserSettings.PATH

var _handlers := {}  # key -> [[Callable, its owner's id]]


## Switches to the file at `file_path` (main and tests) and applies every
## handler with the values there.
func open(file_path: String) -> void:
	path = file_path
	for key: String in _handlers.keys():
		_apply(key, get_value(key))


func get_value(key: String) -> Variant:
	if key == UserSettings.UI_SCALE:
		return UserSettings.ui_scale(path)  # the OS text size until chosen
	return UserSettings.get_value(key, path)


## Saves at once, announces it and applies it.
func set_value(key: String, value: Variant) -> void:
	UserSettings.set_value(key, value, path)
	changed.emit(key, value)
	_apply(key, value)


func on(owner_object: Object, key: String, handler: Callable) -> void:
	assert(SettingsSchema.entry(key) != {}, "%s is not in SettingsSchema" % key)
	assert(not (owner_object is RefCounted and handler.is_custom()), "%s: a lambda keeps its model alive, use a method" % key)
	if not _handlers.has(key):
		_handlers[key] = []
	(_handlers[key] as Array).append([handler, owner_object.get_instance_id()])
	handler.call(get_value(key))


func has_handler(key: String) -> bool:
	_prune(key)
	return not (_handlers.get(key, []) as Array).is_empty()


func _apply(key: String, value: Variant) -> void:
	_prune(key)
	for h: Array in _handlers.get(key, []):
		(h[0] as Callable).call(value)


func _prune(key: String) -> void:
	if _handlers.has(key):
		# By object id: a freed object's lambda still says it is valid.
		_handlers[key] = (_handlers[key] as Array).filter(func(h: Array) -> bool:
			return is_instance_id_valid(h[1]) and not (instance_from_id(h[1]) as Object).is_queued_for_deletion())
