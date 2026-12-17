class_name AddressModel
extends ScreenModel
## The phone's address sheet (plan M6.11; a Screen since S3): what to type
## and the commands that do not fit the compact bar. The sheet only asks:
## `submitted` opens an address, `command` runs a Commands id (main runs it
## like a shortcut). BrowserShell says which commands can run now.

signal submitted(address: String)
signal command(id: StringName)
signal typing_changed(typing: bool)

## Commands shown as chips, in order: id, icon, label.
const COMMANDS := [
	[&"forward", &"chevron-right", "Forward"],
	[&"reload", &"rotate-cw", "Reload"],
	[&"bookmark", &"star", "Bookmark"],
	[&"share", &"share-2", "Share"],
	[&"home", &"house", "Home"],
	[&"settings", &"settings", "Settings"],
]

var _disabled := {}  # id -> true


## Greys out a command that cannot run now (no Forward, nothing to reload).
func set_enabled(id: StringName, on: bool) -> void:
	if on == is_enabled(id):
		return
	if on:
		_disabled.erase(id)
	else:
		_disabled[id] = true
	notify_changed()


func is_enabled(id: StringName) -> bool:
	return not _disabled.has(id)


func submit(text: String) -> bool:
	text = text.strip_edges()
	if text == "":
		return false
	submitted.emit(text)
	return true


func run(id: StringName) -> void:
	command.emit(id)


func set_typing(on: bool) -> void:
	typing_changed.emit(on)


## Places matching what is typed, as SuggestList rows: bookmarks (a star)
## and history (a clock). Static, so any address field can use it.
static func suggest(text: String, limit: int) -> Array:
	var places := Services.places
	if places == null:
		return []
	var out := []
	for s: Dictionary in places.suggest(text, limit):
		var titled: bool = s.title != ""
		# A picture when the space left one (a file check, no decoding here).
		var thumb: String = places.thumbnail_path(s.address) if places.has_method(&"thumbnail_path") else ""
		out.append({text = s.title if titled else s.address, detail = s.address if titled else "",
			icon = &"star" if s.bookmark else &"history", value = s.address,
			thumb_path = thumb if thumb != "" and FileAccess.file_exists(thumb) else ""})
	return out


## Loads a suggestion's picture off the main thread (SuggestList.load_thumb).
static func load_thumb(path: String, done: Callable) -> void:
	var places := Services.places
	if places and places.has_method(&"load_thumbnail"):
		places.load_thumbnail(path, done)
	else:
		done.call(null)
