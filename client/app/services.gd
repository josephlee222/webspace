extends Node
## Services by name, registered as the `Services` autoload. Screen models get
## what they need from here instead of naming autoloads, so a test can swap in
## a fake (a Places with 1,000 visits, a runtime that is offline) without
## touching the app.
##
## The app's own autoloads are provided at start; main adds the runtime,
## presence and identity once they exist.

signal provided(name: StringName)

const PLACES := &"places"
const RUNTIME := &"runtime"
const PRESENCE := &"presence"
const IDENTITY := &"identity"
const HANDOVER := &"handover"

var _items := {}
var _defaults := {}


func _ready() -> void:
	_defaults[PLACES] = get_node_or_null(^"/root/Places")
	_items = _defaults.duplicate()


func provide(service: StringName, object: Object) -> void:
	_items[service] = object
	provided.emit(service)


## The service, or null.
func find(service: StringName) -> Object:
	var o: Variant = _items.get(service)
	return o if is_instance_valid(o) else null  # freed with the app that gave it


## Puts back what the app provides at start (tests call this after a fake).
func restore(service: StringName) -> void:
	if _defaults.has(service):
		provide(service, _defaults[service])
	else:
		_items.erase(service)
		provided.emit(service)


var places: Object:
	get:
		return find(PLACES)
