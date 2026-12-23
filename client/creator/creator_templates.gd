class_name CreatorTemplates
extends RefCounted
## What New space starts from (docs/creating.md): the finished spaces and
## blank grounds bundled with the app (res://creator/templates, made by
## tools/gltfgen/templates.py and listed in its templates.json) and the ones
## the person saved from their own spaces, one folder each under
## user://creator-templates/<id>/ with template.json and source/.
##
## A template is a Dictionary: name (a saved one's is "my-<id>"), kind, title,
## line, and for a finished one about, players [least, most], seconds (a
## round's length, for a game), pieces (how many) and yours, the "Make it
## yours" list: [{text, and piece, game or tool}]. A saved one has `base`, the
## bundled template it came from.

const BUNDLED := "res://creator/templates"
const INDEX := "templates.json"
const PICTURES := "res://creator/thumbs"
const ROOT := "user://creator-templates"
const META := "template.json"
const MINE := "my-"
## The kinds, in the order New space shows them.
const KINDS: Array[StringName] = [&"game", &"place", &"blank", &"mine"]

## Where new CreatorTemplates keep the saved ones when given no folder (the
## screen catalog points it at a scratch folder).
static var default_root := ROOT
static var _bundled: Array[Dictionary] = []

var root := ROOT


func _init(folder := "") -> void:
	root = folder if folder != "" else default_root


## The bundled ones, in the order New space shows them.
static func bundled() -> Array[Dictionary]:
	if _bundled.is_empty():
		var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(BUNDLED.path_join(INDEX)))
		if doc is Dictionary:
			_bundled.assign(doc.get("templates", []))
	return _bundled


## A bundled template by name, or {}.
static func find(name: String) -> Dictionary:
	for t in bundled():
		if t.name == name:
			return t
	return {}


## A bundled template's picture, or null.
static func picture(name: String) -> Texture2D:
	if find(name).is_empty():
		return null
	for ext: String in ["webp", "png"]:  # drawn by the app; blank ground by wsd
		var path := PICTURES.path_join("%s.%s" % [name, ext])
		if ResourceLoader.exists(path):
			return load(path)
	return null


## The saved ones, newest first.
func mine() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(root):
		return out  # nothing saved yet
	for id in DirAccess.get_directories_at(root):
		var t := _read(id)
		if not t.is_empty():
			out.append(t)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.made > b.made if a.made != b.made else String(a.name) < String(b.name))
	return out


## Where a template's source is, or "" for no such template.
func source_dir(name: String) -> String:
	if name.begins_with(MINE):
		var id := name.trim_prefix(MINE)
		return _folder(id).path_join(CreatorProjects.SOURCE_DIR) if not _read(id).is_empty() else ""
	return BUNDLED.path_join(name) if not find(name).is_empty() else ""


## The bundled template a template or a saved one goes back to: whose picture
## stands for the spaces made from it.
func base_of(name: String) -> String:
	return String(_read(name.trim_prefix(MINE)).get("base", "")) if name.begins_with(MINE) else name


## Keeps a copy of project `id` as a template called `title`: its name, or ""
## when it could not be written. Call from a worker: it copies the source.
func save(projects: CreatorProjects, id: String, title: String) -> String:
	var m := projects.meta(id)
	if m.is_empty():
		return ""
	var fresh := CreatorProjects.new_id(root)
	if not CreatorProjects.copy_tree(projects.source_dir(id), _folder(fresh).path_join(CreatorProjects.SOURCE_DIR)):
		CreatorProjects.remove_tree(_folder(fresh))
		return ""
	var doc: Variant = WebspaceVoxelWorld.parse_source(FileAccess.get_file_as_string(
		projects.source_dir(id).path_join(CreatorProjects.SOURCE_FILE)))
	var keep := {"title": CreatorProjects.clean_title(title), "base": m.template, "made": Time.get_unix_time_from_system(),
		"pieces": (doc.get("pieces", []) as Array).size() if doc is Dictionary else 0}
	if not CreatorProjects.write_file(_folder(fresh).path_join(META), JSON.stringify(keep, "  ").to_utf8_buffer()):
		CreatorProjects.remove_tree(_folder(fresh))
		return ""
	return MINE + fresh


## Removes a saved one; the spaces made from it stay.
func remove(name: String) -> bool:
	var id := name.trim_prefix(MINE)
	return name.begins_with(MINE) and not _read(id).is_empty() and CreatorProjects.remove_tree(_folder(id))


func _folder(id: String) -> String:
	return root.path_join(id)


func _read(id: String) -> Dictionary:
	if not CreatorProjects.valid_id(id):
		return {}
	var path := _folder(id).path_join(META)
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	if not data is Dictionary:
		return {}
	var d: Dictionary = data
	return {"name": MINE + id, "kind": "mine", "title": CreatorProjects.clean_title(String(d.get("title", ""))),
		"base": String(d.get("base", "")), "made": float(d.get("made", 0.0)), "pieces": int(d.get("pieces", 0))}
