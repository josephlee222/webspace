class_name AvatarImportModel
extends ScreenModel
## Avatar import's data and actions (v0.2 M9.5): pick a file, import it
## (AvatarImporter), show what was found against the phone budget, then
## Use or Delete. Also shows an avatar imported before (show(id)).

enum Step { IDLE, PICKING, IMPORTING, DONE, FAILED }

## Labels of the budget lines (core's measure keys); values are data.
const MEASURES := {
	"bytes": "File size",
	"triangles": "Triangles",
	"textures": "Textures",
	"texture_side": "Largest texture",
	"materials": "Materials",
	"bones": "Bones",
	"spring_chains": "Spring chains",
}
const FORMATS := {
	"of": "%s of %s",
	"px": "%s px",
	"mb": "%.1f MB",
	"kb": "%d KB",
}
const PORTRAIT_PX := 128
const EXTENSIONS: PackedStringArray = ["vrm", "glb"]

var step := Step.IDLE
## The avatar on show ("" when none was stored).
var id := ""
## ErrorCatalog kind when the import failed ("" otherwise).
var error_kind := ""
var title := ""
var author := ""
var format := ""
var file_name := ""
## [{label, value, ok}] for the budget lines.
var checks: Array[Dictionary] = []
## Humanoid bones the file lacks (error "avatar_bones").
var missing: Array = []
## How many bones just follow their parents.
var unplaced := 0
## The built avatar to preview, or null.
var scene: PackedScene

## Tests swap the picker: func() -> {ok, cancelled, name, bytes, too_large}.
var picker: Callable


## Lets the person pick a file and imports it. False when they cancelled.
func start_import() -> bool:
	_clear()
	step = Step.PICKING
	notify_changed()
	var picked: Dictionary
	if picker.is_valid():
		picked = await picker.call()
	else:
		picked = await FilePicker.new().pick(TranslationServer.translate("Choose an avatar"), EXTENSIONS,
			AvatarImporter.HARD_LIMIT)
	if picked.get("cancelled", false):
		step = Step.IDLE
		notify_changed()
		return false
	file_name = String(picked.get("name", ""))
	if picked.get("too_large", false) or not picked.get("ok", false):
		_fail("avatar_too_large" if picked.get("too_large", false) else "avatar_unreadable")
		return true
	step = Step.IMPORTING
	notify_changed()
	var r := await AvatarImporter.new().import_bytes(picked.bytes, file_name)
	_take(r)
	return true


## Shows an avatar imported before.
func show(avatar_id: String) -> void:
	_clear()
	id = avatar_id
	var m := AvatarLibrary.meta(id)
	title = AvatarLibrary.title(id)
	author = String(m.get("author", ""))
	format = String(m.get("format", ""))
	file_name = String(m.get("file_name", ""))
	unplaced = int(m.get("unplaced", 0))
	checks = lines(m.get("measures", []))
	step = Step.IMPORTING
	notify_changed()
	scene = await AvatarLibrary.load_scene(id)
	step = Step.DONE if scene else Step.FAILED
	error_kind = "" if scene else "avatar_unreadable"
	notify_changed()


## The error to show ({} when none): ErrorCatalog's entry.
func error() -> Dictionary:
	return ErrorCatalog.describe(error_kind, "") if error_kind != "" else {}


func in_use() -> bool:
	return id != "" and Settings.get_value(UserSettings.AVATAR) == AvatarLibrary.setting_of(id)


## Wear it: Settings > Avatar becomes this avatar.
func use() -> void:
	if step == Step.DONE and id != "":
		Settings.set_value(UserSettings.AVATAR, AvatarLibrary.setting_of(id))
		notify_changed()


## Removes it; if it was worn, the default built-in avatar comes back.
func remove() -> void:
	if id == "":
		return
	if in_use():
		Settings.set_value(UserSettings.AVATAR, String(AvatarCatalog.DEFAULT))
	AvatarLibrary.remove(id)
	_clear()
	notify_changed()


## Its name in the avatar grid.
func rename(new_title: String) -> void:
	var t := new_title.strip_edges()
	if id == "" or t == "":
		return
	var m := AvatarLibrary.meta(id)
	m.title = t
	AvatarLibrary.save_meta(id, m)
	title = t
	notify_changed()


func needs_portrait() -> bool:
	return step == Step.DONE and id != "" and AvatarLibrary.portrait(id) == null


func save_portrait(image: Image) -> void:
	if image and id != "":
		AvatarLibrary.save_portrait(id, image)


## Budget lines from core's measures: [{label, value, ok}].
static func lines(measures: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m: Dictionary in measures:
		var key := String(m.get("key", ""))
		if not MEASURES.has(key):
			continue
		var value := int(m.get("value", 0))
		var limit := int(m.get("limit", 0))
		out.append({label = MEASURES[key], value = _of(key, value, limit), ok = value <= limit})
	return out


static func _of(key: String, value: int, limit: int) -> String:
	var fmt := func(n: int) -> String:
		match key:
			"bytes":
				return FORMATS.kb % ceili(n / 1024.0) if n < 1048576 else FORMATS.mb % (n / 1048576.0)
			"texture_side":
				return FORMATS.px % _grouped(n)
		return _grouped(n)
	return TranslationServer.translate(FORMATS.of) % [fmt.call(value), fmt.call(limit)]


## 23400 -> "23 400" (a space groups thousands in every language we ship).
static func _grouped(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = " " + s.right(3) + out
		s = s.left(s.length() - 3)
	return ("-" if n < 0 else "") + s + out


func _take(r: AvatarImporter.Result) -> void:
	id = r.id if r.ok else ""
	file_name = r.file_name
	title = String(r.info.get("title", ""))
	if title == "":
		title = file_name.get_basename()
	author = String(r.info.get("author", ""))
	format = String(r.info.get("format", ""))
	checks = lines(r.info.get("measures", []))
	missing = r.missing
	unplaced = r.unplaced.size()
	if not r.ok:
		_fail("avatar_" + r.error)
		return
	scene = AvatarLibrary.cached(id)
	step = Step.DONE
	notify_changed()


func _fail(kind: String) -> void:
	error_kind = kind
	step = Step.FAILED
	notify_changed()


func _clear() -> void:
	id = ""
	error_kind = ""
	title = ""
	author = ""
	format = ""
	file_name = ""
	checks = []
	missing = []
	unplaced = 0
	scene = null
	step = Step.IDLE
