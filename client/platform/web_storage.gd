class_name WebStorage
extends Node
## Keeps user:// in a browser. Godot holds the files in memory there and
## copies them to the browser's storage (IndexedDB) after a FileAccess write;
## this covers what it leaves out:
##
## - Places are written by the native library, which Godot doesn't see, so a
##   change there asks for a copy too.
## - A copy fails when a new file goes away while it runs, and Godot doesn't
##   try again. Copying every few seconds makes up for that, and writes
##   nothing when nothing changed.
## - Browsers may clear a site's storage when space runs low or after a week
##   away. Asking for persistent storage stops that where the browser agrees.
##
## `blocked()` is true where the browser keeps nothing at all (some private
## windows); the app says so (AppWebStorage).

const SETTLE_S := 0.5  # the save is done by then, and a burst of changes over
const REPEAT_S := 10.0

## func(): copies user:// to the browser's storage. Tests count the calls.
var copy: Callable = _copy


## In a browser that stores nothing for this page.
static func blocked() -> bool:
	return OS.has_feature("web") and not OS.is_userfs_persistent()


func _init() -> void:
	name = "WebStorage"


func _ready() -> void:
	var settle := _timer(SETTLE_S, true)
	Places.changed.connect(settle.start)
	_timer(REPEAT_S, false).start()
	ask_to_keep()


func _timer(seconds: float, once: bool) -> Timer:
	var t := Timer.new()
	t.wait_time = seconds
	t.one_shot = once
	t.timeout.connect(func() -> void: copy.call())
	add_child(t)
	return t


## Chrome and Safari decide on their own; Firefox would ask the person, who
## has done nothing yet that is worth a question.
func ask_to_keep() -> void:
	if not OS.has_feature("web"):
		return
	var navigator := JavaScriptBridge.get_interface("navigator")
	if navigator and navigator.storage and not str(navigator.userAgent).contains("Firefox"):
		navigator.storage.persist()


static func _copy() -> void:
	JavaScriptBridge.force_fs_sync()
