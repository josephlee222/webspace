class_name CreatorStamps
extends RefCounted
## The editor's stamps (0.4.0 M23-C, docs/creating.md): small ready-made
## models (res://creator/stamps, made by tools/gltfgen/stamps.py) and the
## ones a creator saved from a selection (user://creator/stamps/<name>.json).
## A stamp is written into a layer as plain cubes: fit() turns its colours
## into the layer's (the same colour if the layer has it, else a free slot,
## else the nearest) and its cubes into the layer's cube size.
##
## Stamps hold cells[x + sx * (z + sz * y)] (WebspaceVoxelWorld.copy and
## paste), a palette (255 sRGB colours, colour 1 first), their cube size
## and which colours glow or are water.

const DIR := "res://creator/stamps"
const CATALOG := "stamps.json"
const FORMAT := "webspace-stamps/1"
const USER_FORMAT := "webspace-stamp/1"
const MINE := "mine"
## A saved stamp is at most this many cubes a side (the editor's paste
## limit is larger; this keeps files and fitting quick).
const SAVE_MAX_SIDE := 64
const NAME_MAX := 32

## Where saved stamps live; tests point it at a scratch folder.
static var user_dir := "user://creator/stamps"

## [{name, title}] in sheet order; "mine" first when there are saved ones.
var categories: Array[Dictionary] = []
## Every stamp: {name, title, category, voxel, size: [x, y, z], kinds, user}.
var entries: Array[Dictionary] = []
var _cache := {}


func _init() -> void:
	reload()


func reload() -> void:
	categories.clear()
	entries.clear()
	_cache.clear()
	var c: Variant = JSON.parse_string(FileAccess.get_file_as_string(DIR.path_join(CATALOG)))
	if c is Dictionary and c.get("format") == FORMAT:
		for cat: Variant in c.get("categories", []):
			categories.append({name = String(cat.name), title = String(cat.title)})
		for e: Variant in c.get("stamps", []):
			var entry: Dictionary = (e as Dictionary).duplicate(true)
			entry["user"] = false
			entries.append(entry)
	var mine: Array[Dictionary] = []
	var saved := DirAccess.get_files_at(user_dir) if DirAccess.dir_exists_absolute(user_dir) else PackedStringArray()
	for file in saved:
		if file.ends_with(".json"):
			var s := _read_user(file.get_basename())
			if not s.is_empty():
				mine.append({name = file.get_basename(), title = String(s.title), category = MINE, voxel = s.voxel,
					size = [s.size.x, s.size.y, s.size.z], kinds = s.kinds, user = true})
	if not mine.is_empty():
		mine.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a.title) < String(b.title))
		categories.push_front({name = MINE, title = TranslationServer.translate("Saved by you")})
		mine.append_array(entries)
		entries = mine


## Stamps of `category` ("" for all) whose title holds `text`.
func find(category := "", text := "") -> Array[Dictionary]:
	var needle := text.strip_edges().to_lower()
	var out: Array[Dictionary] = []
	for e in entries:
		if (category == "" or e.category == category) and (needle == "" or String(e.title).to_lower().contains(needle)):
			out.append(e)
	return out


func entry(name: String) -> Dictionary:
	for e in entries:
		if e.name == name:
			return e
	return {}


## The stamp's picture (built-in ones), or null.
func picture(name: String) -> Texture2D:
	var path := DIR.path_join("thumbs/%s.png" % name)
	return load(path) as Texture2D if ResourceLoader.exists(path) else null


## The stamp itself: {size: Vector3i, cells, palette, voxel, kinds,
## used: PackedInt32Array (colours it uses)}, or {}.
func stamp(name: String) -> Dictionary:
	if _cache.has(name):
		return _cache[name]
	var e := entry(name)
	var s := {}
	if e.get("user", false):
		s = _read_user(name)
	elif not e.is_empty():
		var file := FileAccess.get_file_as_bytes(DIR.path_join("%s.vox" % name))
		s = WebspaceVoxelWorld.read_stamp(file)
		if not s.is_empty():
			s["voxel"] = float(e.voxel)
			s["kinds"] = e.get("kinds", {})
	if not s.is_empty():
		s["used"] = used_colours(s.cells)
		_cache[name] = s
	return s


## Saves cubes copied from `layer` of `world` (a WebspaceVoxelWorld.copy)
## as a stamp called `title`: its name, or "" when it couldn't.
func save(title: String, copied: Dictionary, world: WebspaceVoxelWorld, layer: int, layer_entry: Dictionary) -> String:
	var kinds := {}
	for c in used_colours(copied.get("cells", PackedByteArray())):
		var k := CreatorPalette.kind_of(layer_entry, c)
		if k != CreatorPalette.Kind.SOLID:
			kinds[str(c)] = CreatorPalette.KEYS[k]
	return save_cells(title, copied.get("size", Vector3i.ZERO), copied.get("cells", PackedByteArray()),
		world.get_palette(layer), world.layer_voxel(layer), kinds)


## Saves `cells` (x + size.x * (z + size.z * y), colours into `palette`,
## sRGB, colour 1 first) of `voxel`-metre cubes as a stamp called `title`:
## the editor's Save as stamp, and a build canvas's Add to my stamps (0.4.0
## M25.3). `kinds` names the colours that glow or are water ({"3":
## "glow"}). Its name, or "" when it is too big or could not be written.
func save_cells(title: String, size: Vector3i, cells: PackedByteArray, palette: PackedColorArray, voxel: float,
		kinds := {}) -> String:
	if size.x <= 0 or size.y <= 0 or size.z <= 0 or maxi(size.x, maxi(size.y, size.z)) > SAVE_MAX_SIDE \
			or cells.size() != size.x * size.y * size.z:
		return ""
	var name := _file_name(title)
	var colours := []
	for c in palette:
		colours.append(c.to_html(false))
	var doc := {"format": USER_FORMAT, "title": title.strip_edges().left(NAME_MAX), "voxel": voxel,
		"size": [size.x, size.y, size.z], "palette": colours, "kinds": kinds,
		"cells": Marshalls.raw_to_base64(cells.compress(FileAccess.COMPRESSION_DEFLATE)),
		"cells_size": cells.size()}
	DirAccess.make_dir_recursive_absolute(user_dir)
	var f := FileAccess.open(user_dir.path_join(name + ".json"), FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify(doc, " ") + "\n")
	f.close()
	reload()
	return name


func remove_saved(name: String) -> void:
	DirAccess.remove_absolute(user_dir.path_join(name + ".json"))
	reload()


## Turns `s` (a stamp()) into cubes for `layer`: colours become the layer's
## (adding the missing ones to free slots and setting their kinds in
## `layer_entry`) and its cubes the layer's size. {size, cells}, or {}
## when it would be too big; palette_changed says whether colours were
## added to the layer.
static func fit(s: Dictionary, world: WebspaceVoxelWorld, layer: int, layer_entry: Dictionary) -> Dictionary:
	var map := PackedByteArray()
	map.resize(256)
	var palette := world.get_palette(layer)
	var counts := world.colour_counts(layer)
	var taken := {}
	var free_slot := CreatorPalette.MAX_COLOURS
	var stamp_palette: PackedColorArray = s.palette
	var kinds: Dictionary = s.get("kinds", {})
	var did_change := false
	for c: int in s.used:
		var want: Color = stamp_palette[c - 1] if c - 1 < stamp_palette.size() else Color.MAGENTA
		var kind := _kind(kinds.get(str(c), ""))
		var hit := -1
		for i in palette.size():
			if palette[i].to_html(false) == want.to_html(false) and CreatorPalette.kind_of(layer_entry, i + 1) == kind \
					and (counts[i + 1] > 0 or taken.has(i + 1) or palette[i].r + palette[i].g + palette[i].b > 0.0):
				hit = i + 1
				break
		while hit < 0 and free_slot >= 1:
			if counts[free_slot] == 0 and not taken.has(free_slot):
				hit = free_slot
				world.set_colour(layer, hit, want)
				palette[hit - 1] = want
				CreatorPalette.set_kind(layer_entry, hit, kind)
				did_change = true
			free_slot -= 1
		if hit < 0:
			hit = _nearest(palette, want)
		taken[hit] = true
		map[c] = hit
	var sv := float(s.voxel)
	var lv := world.layer_voxel(layer)
	var up := maxi(roundi(sv / lv), 1)
	var down := maxi(roundi(lv / sv), 1)
	var out := WebspaceVoxelWorld.fit_stamp({size = s.size, cells = s.cells}, up, down, map)
	if not out.is_empty():
		out["palette_changed"] = did_change
	return out


## Colours a cell array uses, ascending.
static func used_colours(cells: PackedByteArray) -> PackedInt32Array:
	var seen := PackedByteArray()
	seen.resize(256)
	for c in cells:
		seen[c] = 1
	var out := PackedInt32Array()
	for c in range(1, 256):
		if seen[c] != 0:
			out.append(c)
	return out


static func _kind(name: Variant) -> CreatorPalette.Kind:
	match String(name):
		"glow":
			return CreatorPalette.Kind.GLOW
		"water":
			return CreatorPalette.Kind.WATER
	return CreatorPalette.Kind.SOLID


static func _nearest(palette: PackedColorArray, want: Color) -> int:
	var best := 1
	var best_d := INF
	for i in palette.size():
		var p := palette[i]
		var d := Vector3(p.r - want.r, p.g - want.g, p.b - want.b).length_squared()
		if d < best_d:
			best_d = d
			best = i + 1
	return best


func _read_user(name: String) -> Dictionary:
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(user_dir.path_join(name + ".json")))
	if not d is Dictionary or d.get("format") != USER_FORMAT or not d.get("size") is Array:
		return {}
	var size := Vector3i(int(d.size[0]), int(d.size[1]), int(d.size[2]))
	var cells := Marshalls.base64_to_raw(String(d.get("cells", ""))).decompress(int(d.get("cells_size", 0)),
		FileAccess.COMPRESSION_DEFLATE)
	if size.x <= 0 or cells.size() != size.x * size.y * size.z:
		return {}
	var palette := PackedColorArray()
	for h: Variant in d.get("palette", []):
		palette.append(Color.html(String(h)) if Color.html_is_valid(String(h)) else Color.BLACK)
	return {title = String(d.get("title", name)), size = size, cells = cells, palette = palette,
		voxel = float(d.get("voxel", 0.25)), kinds = d.get("kinds", {}) if d.get("kinds") is Dictionary else {}}


## A file name for `title`: letters and digits, made unique.
func _file_name(title: String) -> String:
	var base := ""
	for ch in title.strip_edges().to_lower().replace(" ", "_"):
		if "abcdefghijklmnopqrstuvwxyz0123456789_".contains(ch):
			base += ch
	base = base.left(NAME_MAX)
	if base == "":
		base = "stamp"
	var name := base
	var n := 2
	while FileAccess.file_exists(user_dir.path_join(name + ".json")) or not entry(name).is_empty():
		name = "%s_%d" % [base, n]
		n += 1
	return name
