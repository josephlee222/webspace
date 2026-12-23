class_name CreatorSource
extends RefCounted
## One space open in the editor (docs/creating.md): its voxspace.json as a
## Dictionary (WebspaceVoxelWorld keeps ints and floats apart, so a save the
## editor didn't change is byte for byte the file it read) and its layers in a
## WebspaceVoxelWorld, doc.layers[i] being world layer i.
##
## open() reads files: call it on a worker (rule 4). Saving is in two
## halves so the main thread never waits on the disk: take_save() on the
## main thread (bounds and voxspace.json text, quick), then write() on a
## worker (layer files from the thread-safe world, and the disk).
## Autosave: note_edit()/note_doc() after changes, autosave_due() each
## frame or tick, AUTOSAVE_MS after the first unsaved change.
##
## Layers with no cubes are kept out of voxspace.json (the kit, wsd and the
## app read an empty .vox as a broken file) and parked under
## editor.empty_layers until they get cubes.

## Longest layer name the editor gives.
const LAYER_NAME_MAX := 24
const AUTOSAVE_MS := 10000
const MAX_SOURCE_BYTES := 16 * 1024 * 1024

var dir := ""
var doc: Dictionary = {}
var world := WebspaceVoxelWorld.new()
## Why open() failed ("" when it didn't).
var error := ""

var _mutex := Mutex.new()
var _dirty_layers := {}  # layer index -> true
var _doc_dirty := false
var _first_change_ms := -1


## Opens the source in `folder`; check .error.
static func open(folder: String) -> CreatorSource:
	var s := CreatorSource.new()
	s.dir = folder
	s.error = s._load()
	return s


func _load() -> String:
	var path := dir.path_join(CreatorProjects.SOURCE_FILE)
	if not FileAccess.file_exists(path):
		return tr("no voxspace.json in %s") % dir
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() > MAX_SOURCE_BYTES:
		return "voxspace.json could not be read"
	var parsed: Variant = WebspaceVoxelWorld.parse_source(f.get_as_text())
	if not parsed is Dictionary:
		return "voxspace.json is not valid JSON"
	doc = parsed
	CreatorPhotos.sweep(dir, f.get_as_text())
	_restore_empty_layers()
	var layers: Array = doc.get("layers", [])
	for i in layers.size():
		var entry: Dictionary = layers[i] if layers[i] is Dictionary else {}
		var rel := String(entry.get("file", ""))
		if not safe_path(rel):
			return tr("layer %d: its file must be a .vox path inside the folder") % i
		var bytes := PackedByteArray()
		if FileAccess.file_exists(dir.path_join(rel)):
			bytes = FileAccess.get_file_as_bytes(dir.path_join(rel))
		var e := world.add_layer(entry, bytes)
		if e != "":
			return tr("layer %s: %s") % [entry.get("name", i), e]
	return ""


## Marks a layer's cubes changed (after a world edit).
func note_edit(layer: int) -> void:
	_mutex.lock()
	_dirty_layers[layer] = true
	_mark_change()
	_mutex.unlock()


## Marks voxspace.json changed (the editor changed doc).
func note_doc() -> void:
	_mutex.lock()
	_doc_dirty = true
	_mark_change()
	_mutex.unlock()


func has_changes() -> bool:
	_mutex.lock()
	var any := _doc_dirty or not _dirty_layers.is_empty()
	_mutex.unlock()
	return any


func autosave_due(now_ms: int = Time.get_ticks_msec()) -> bool:
	_mutex.lock()
	var due := _first_change_ms >= 0 and now_ms - _first_change_ms >= AUTOSAVE_MS
	_mutex.unlock()
	return due


## The save to write, taken on the main thread: {dir, text, layers:
## [[index, file]], world}; {} when nothing changed. Changes made after it
## go into the next save.
func take_save() -> Dictionary:
	_mutex.lock()
	var layers := _dirty_layers.keys()
	var doc_dirty := _doc_dirty
	_dirty_layers.clear()
	_doc_dirty = false
	_first_change_ms = -1
	_mutex.unlock()
	if layers.is_empty() and not doc_dirty:
		return {}
	layers.sort()
	var entries: Array = doc.get("layers", [])
	var files: Array = []
	for i: int in layers:
		if i < 0 or i >= entries.size() or i >= world.layer_count():
			continue
		# New cubes past the bounds widen them, as the kit needs.
		if world.fit_bounds(i):
			entries[i]["bounds"] = world.layer_bounds(i)
		files.append([i, String(entries[i].get("file", ""))])
	return {"dir": dir, "text": WebspaceVoxelWorld.dump_source(_saved_doc()), "layers": files, "world": world}


## Writes a save from take_save() (on a worker): "" or what failed.
static func write(save: Dictionary) -> String:
	if save.is_empty():
		return ""
	var folder := String(save.dir)
	var w: WebspaceVoxelWorld = save.world
	for item: Array in save.layers:
		var rel := String(item[1])
		if not safe_path(rel):
			return translate("layer %d has no safe file name") % item[0]
		if w.layer_cubes(item[0]) == 0:
			continue  # parked under editor.empty_layers; its old file stays
		if not CreatorProjects.write_file(folder.path_join(rel), w.write_layer(item[0])):
			return translate("could not write %s") % rel
	var path := folder.path_join(CreatorProjects.SOURCE_FILE)
	if not CreatorProjects.write_file(path, String(save.text).to_utf8_buffer()):
		return "could not write voxspace.json"
	return ""


## Saves now on the calling thread (leaving the editor, tests).
func save_now() -> String:
	return write(take_save())


## A path inside the source folder ending in .vox (as voxspace.py checks).
static func safe_path(rel: String) -> bool:
	if rel == "" or rel.begins_with("/") or rel.contains("\\") or rel.contains(":") or not rel.ends_with(".vox"):
		return false
	for part in rel.split("/"):
		if part == "" or part == "." or part == "..":
			return false
	return true


func _mark_change() -> void:
	if _first_change_ms < 0:
		_first_change_ms = Time.get_ticks_msec()


## doc as voxspace.json keeps it: layers without cubes move to
## editor.empty_layers.
func _saved_doc() -> Dictionary:
	var entries: Array = doc.get("layers", [])
	var kept: Array = []
	var parked: Array = []
	for i in entries.size():
		if i < world.layer_count() and world.layer_cubes(i) == 0:
			parked.append(entries[i])
		else:
			kept.append(entries[i])
	if parked.is_empty() and not doc.get("editor", {}).has("empty_layers"):
		return doc
	var out := doc.duplicate()
	out["layers"] = kept
	var editor: Dictionary = (doc.get("editor", {}) as Dictionary).duplicate()
	if parked.is_empty():
		editor.erase("empty_layers")
	else:
		editor["empty_layers"] = parked
	if editor.is_empty():
		out.erase("editor")
	else:
		out["editor"] = editor
	return out


## Brings parked empty layers back into doc.layers (at the end).
func _restore_empty_layers() -> void:
	var editor: Variant = doc.get("editor")
	if not editor is Dictionary or not (editor as Dictionary).has("empty_layers"):
		return
	var layers: Array = doc.get("layers", [])
	for entry: Variant in editor["empty_layers"]:
		if entry is Dictionary:
			layers.append(entry)
	doc["layers"] = layers
	editor.erase("empty_layers")
	if (editor as Dictionary).is_empty():
		doc.erase("editor")


## A layer name the kit accepts (letters, digits, _ . + -), or "".
static func clean_layer_name(name: String) -> String:
	var out := ""
	for ch in name.strip_edges().replace(" ", "_"):
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch in "_.+-":
			out += ch
	return out.left(LAYER_NAME_MAX)


## Text for people, in their language (static code has no tr()).
static func translate(s: String) -> String:
	return TranslationServer.translate(s)
