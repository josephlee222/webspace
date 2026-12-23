class_name CreatorProjects
extends RefCounted
## The spaces a creator makes in the app (docs/creating.md): one folder each
## under user://creator/<id>/, holding project.json (title, template, when it
## was made and last saved, how far its "Make it yours" list is) and source/,
## the voxel space source (voxspace.json + voxels/*.vox) the editor saves and
## wsd builds. New spaces start as a copy of a template (CreatorTemplates).
## File work: call from a worker thread (rule 4) when it may be slow (create
## copies a few hundred kilobytes).

const ROOT := "user://creator"
const META := "project.json"
const SOURCE_DIR := "source"
const PICTURE := "picture.webp"
const PICTURE_WIDTH := 320
const SOURCE_FILE := "voxspace.json"
const ID_CHARS := "abcdefghijklmnopqrstuvwxyz234567"
const ID_LENGTH := 10
const TITLE_MAX := 64

## Where new CreatorProjects look when given no folder (the screen catalog
## points it at a scratch folder for the models the app makes itself).
static var default_root := ROOT

## Where projects live; tests point it at a scratch folder.
var root := ROOT


func _init(folder := "") -> void:
	root = folder if folder != "" else default_root


## Every project, last saved first: [{id, title, template, made, changed}]
## (times in Unix seconds).
func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(root):
		return out
	for id in DirAccess.get_directories_at(root):
		var m := meta(id)
		if not m.is_empty():
			out.append(m)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.changed) > float(b.changed) if a.changed != b.changed else String(a.id) < String(b.id))
	return out


## A new project from a template, titled `title`: its id, or "" when the
## template is unknown or the files could not be written. `templates` has the
## person's own ones.
func create(title: String, template: String, templates := CreatorTemplates.new()) -> String:
	var from := templates.source_dir(template)
	if from == "":
		return ""
	var id := new_id(root)
	var dir := folder(id)
	if DirAccess.make_dir_recursive_absolute(source_dir(id)) != OK:
		return ""
	if not copy_tree(from, source_dir(id)) or not _set_source_title(id, title):
		remove_tree(dir)
		return ""
	var now := Time.get_unix_time_from_system()
	# A space from a template of one's own is made one's own already.
	if not _write_meta(id, {"title": clean_title(title), "template": templates.base_of(template), "made": now, "changed": now,
			"done": [], "yours_away": template.begins_with(CreatorTemplates.MINE)}):
		remove_tree(dir)
		return ""
	return id


func remove(id: String) -> bool:
	if not valid_id(id) or not DirAccess.dir_exists_absolute(folder(id)):
		return false
	return remove_tree(folder(id))


## Renames a project and its space (voxspace.json manifest.title).
func rename(id: String, title: String) -> bool:
	var m := meta(id)
	if m.is_empty() or not _set_source_title(id, title):
		return false
	m.title = clean_title(title)
	m.changed = Time.get_unix_time_from_system()
	return _write_meta(id, m)


## Marks a project saved now (the editor calls it after each save).
func touch(id: String) -> void:
	var m := meta(id)
	if not m.is_empty():
		m.changed = Time.get_unix_time_from_system()
		_write_meta(id, m)


## Keeps how far the "Make it yours" list is: the lines done, and whether the
## list was put away.
func set_yours(id: String, done: Array, away: bool) -> void:
	var m := meta(id)
	if not m.is_empty():
		m.done = done
		m.yours_away = away
		_write_meta(id, m)


## {id, title, template (a bundled one's name), made, changed, done,
## yours_away}, or {} for no such project.
func meta(id: String) -> Dictionary:
	if not valid_id(id):
		return {}
	var text := FileAccess.get_file_as_string(folder(id).path_join(META))
	var data: Variant = JSON.parse_string(text) if text != "" else null
	if not data is Dictionary:
		return {}
	var d: Dictionary = data
	return {
		"id": id,
		"title": String(d.get("title", "")),
		"template": String(d.get("template", "")),
		"made": float(d.get("made", 0.0)),
		"changed": float(d.get("changed", 0.0)),
		"done": (d.get("done", []) as Array).map(func(i: Variant) -> int: return int(i)) if d.get("done") is Array else [],
		"yours_away": bool(d.get("yours_away", false)),
	}


## Keeps `img` as the project's picture on the start page.
func set_picture(id: String, img: Image) -> bool:
	if img.is_compressed() and img.decompress() != OK:
		return false
	if img.get_width() > PICTURE_WIDTH:
		img.resize(PICTURE_WIDTH, maxi(img.get_height() * PICTURE_WIDTH / img.get_width(), 1))
	return write_file(folder(id).path_join(PICTURE), img.save_webp_to_buffer(true, 0.8))


## The project's own picture, or null.
func picture(id: String) -> Texture2D:
	var path := folder(id).path_join(PICTURE)
	if not FileAccess.file_exists(path):
		return null
	var img := Image.new()
	return ImageTexture.create_from_image(img) if img.load_webp_from_buffer(FileAccess.get_file_as_bytes(path)) == OK else null


func folder(id: String) -> String:
	return root.path_join(id)


func source_dir(id: String) -> String:
	return folder(id).path_join(SOURCE_DIR)


## A title as projects keep it: trimmed, one line, at most TITLE_MAX
## characters, never empty.
static func clean_title(title: String) -> String:
	var t := title.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()
	t = t.substr(0, TITLE_MAX).strip_edges()
	return t if t != "" else "My space"


## An id no folder in `where` has.
static func new_id(where: String) -> String:
	var bytes := Crypto.new().generate_random_bytes(ID_LENGTH)
	while true:
		var id := ""
		for b in bytes:
			id += ID_CHARS[b % ID_CHARS.length()]
		if not DirAccess.dir_exists_absolute(where.path_join(id)):
			return id
		bytes = Crypto.new().generate_random_bytes(ID_LENGTH)
	return ""


static func valid_id(id: String) -> bool:
	if id.length() != ID_LENGTH:
		return false
	for c in id:
		if ID_CHARS.find(c) < 0:
			return false
	return true


func _set_source_title(id: String, title: String) -> bool:
	var path := source_dir(id).path_join(SOURCE_FILE)
	var doc: Variant = WebspaceVoxelWorld.parse_source(FileAccess.get_file_as_string(path))
	if not doc is Dictionary:
		return false
	var manifest: Dictionary = doc.get("manifest", {})
	manifest["title"] = clean_title(title)
	doc["manifest"] = manifest
	return write_file(path, WebspaceVoxelWorld.dump_source(doc).to_utf8_buffer())


func _write_meta(id: String, m: Dictionary) -> bool:
	var keep := {"title": m.title, "template": m.template, "made": m.made, "changed": m.changed, "done": m.done,
		"yours_away": m.yours_away}
	return write_file(folder(id).path_join(META), JSON.stringify(keep, "  ").to_utf8_buffer())


## Writes a file whole or not at all: a .part file renamed over the old one,
## so a crash mid-save never leaves half a source.
static func write_file(path: String, bytes: PackedByteArray) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var part := path + ".part"
	var f := FileAccess.open(part, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(bytes)
	var ok := f.get_error() == OK
	f.close()
	if not ok:
		DirAccess.remove_absolute(part)
		return false
	return DirAccess.rename_absolute(part, path) == OK


static func copy_tree(from: String, to: String) -> bool:
	if not DirAccess.dir_exists_absolute(from):
		return false
	DirAccess.make_dir_recursive_absolute(to)
	for name in DirAccess.get_files_at(from):
		if name.ends_with(".import") or name.ends_with(".uid"):
			continue
		var bytes := FileAccess.get_file_as_bytes(from.path_join(name))
		if not write_file(to.path_join(name), bytes):
			return false
	for name in DirAccess.get_directories_at(from):
		if not copy_tree(from.path_join(name), to.path_join(name)):
			return false
	return true


static func remove_tree(path: String) -> bool:
	if not DirAccess.dir_exists_absolute(path):
		return true
	for name in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(name))
	for name in DirAccess.get_directories_at(path):
		remove_tree(path.path_join(name))
	return DirAccess.remove_absolute(path) == OK
