class_name CreatorLayers
extends RefCounted
## The open project's layers and the current layer's colours
## (docs/creating.md). Which layer and colour are in use is CreatorEdit's.

## Something a view shows changed.
signal changed
## Another layer is the current one.
signal chosen
## What was being drawn is dropped (its layer was locked).
signal dropped

## A new layer's build area, metres either side of the middle and up.
const NEW_HALF := 16.0
const NEW_UP := 8.0
const CUBE_SIZES: Array[float] = [0.125, 0.25, 0.5, 1.0]

var project: CreatorProject
var edit: CreatorEdit
var stage: CreatorStage
## Layer index -> true for layers hidden in the editor.
var hidden := {}
## The colour last used on each layer.
var colours := {}


func _init(p: CreatorProject, e: CreatorEdit) -> void:
	project = p
	edit = e


## A project just opened: every layer shows and none is locked.
func reset() -> void:
	hidden.clear()
	colours.clear()
	edit.locked.clear()
	_sync()


func count() -> int:
	return project.source.world.layer_count() if project.source else 0


func has(i: int) -> bool:
	return i >= 0 and i < count()


## voxspace.json's entry of layer `i`.
func entry(i: int) -> Dictionary:
	return project.source.doc.layers[i]


## [{name, voxel, cubes, visible, locked, collide}] in drawing order.
func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in count():
		var w := project.source.world
		var entries: Array = project.source.doc.get("layers", [])
		var e: Dictionary = entries[i] if i < entries.size() and entries[i] is Dictionary else {}
		out.append({name = w.layer_name(i), voxel = w.layer_voxel(i), cubes = w.layer_cubes(i),
			visible = not hidden.has(i), locked = edit.locked.has(i), collide = String(e.get("collide", "auto")) != "none"})
	return out


## The layer edits go to.
func current() -> int:
	return edit.layer


func choose(i: int) -> void:
	if not has(i):
		return
	edit.cancel()
	edit.layer = i
	edit.colour = int(colours.get(i, 1))
	chosen.emit()
	changed.emit()


func set_visible(i: int, on: bool) -> void:
	if on:
		hidden.erase(i)
	else:
		hidden[i] = true
	if stage:
		stage.set_layer_visible(i, on)
	_sync()
	changed.emit()


func set_locked(i: int, on: bool) -> void:
	if on:
		edit.locked[i] = true
	else:
		edit.locked.erase(i)
	edit.cancel()
	dropped.emit()
	changed.emit()


## Solid cubes of the layer stop people (collide auto) or not (none).
func set_collide(i: int, on: bool) -> void:
	_change_entry(i, func(e: Dictionary) -> void: e["collide"] = "auto" if on else "none")


## A new empty layer `name` with `voxel` metre cubes; "" or why not.
func add(name: String, voxel: float) -> String:
	if project.source == null:
		return "no space open"
	name = CreatorSource.clean_layer_name(name)
	if name == "":
		return tr("Use letters, digits, _ . + or - in a layer's name.")
	for l: Dictionary in list():
		if l.name == name:
			return tr("There is already a layer called %s.") % name
	var made := {"name": name, "file": "voxels/%s.vox" % name, "voxel": voxel,
		"bounds": {"lo": [-NEW_HALF, 0.0, -NEW_HALF], "hi": [NEW_HALF, NEW_UP, NEW_HALF]}, "collide": "auto"}
	var e := project.source.world.add_layer(made, PackedByteArray())
	if e != "":
		return e
	(project.source.doc["layers"] as Array).append(made)
	if stage:
		stage.queue_layer(count() - 1)
	choose(count() - 1)
	_sync()
	project.edited_doc()
	return ""


## Removes layer `i` and its cubes (undo can't bring it back: the view
## asks first when it has cubes).
func remove(i: int) -> void:
	if not has(i) or count() <= 1:
		return
	edit.cancel()
	project.source.world.remove_layer(i)
	(project.source.doc["layers"] as Array).remove_at(i)
	if stage:
		stage.remove_layer(i)
	hidden = _without(hidden, i)
	edit.locked = _without(edit.locked, i)
	colours = _without(colours, i)
	edit.layer = clampi(edit.layer - (1 if edit.layer >= i and edit.layer > 0 else 0), 0, count() - 1)
	_sync()
	project.edited_doc()
	project.edited_layers()  # files are written by index
	choose(edit.layer)


## `by_layer` once layer `i` is gone: the later ones move down.
static func _without(by_layer: Dictionary, i: int) -> Dictionary:
	var out := {}
	for k: int in by_layer:
		if k != i:
			out[k - 1 if k > i else k] = by_layer[k]
	return out


func _change_entry(i: int, change: Callable) -> void:
	if not has(i):
		return
	var e := entry(i)
	change.call(e)
	var err := project.source.world.set_layer_entry(i, e)
	if err != "":
		push_warning("creator: layer %d: %s" % [i, err])
		return
	if stage:
		stage.queue_layer(i)
	project.edited_doc()


## Tells the edits which layers show: a tap goes through the hidden ones.
func _sync() -> void:
	var vis := PackedInt32Array()
	for i in count():
		if not hidden.has(i):
			vis.append(i)
	edit.visible_layers = vis


# --- colours -------------------------------------------------------------

## The current layer's colours (sRGB), as many as the bar offers.
func palette() -> PackedColorArray:
	if project.source == null:
		return PackedColorArray()
	var w := project.source.world
	var p := w.get_palette(edit.layer)
	return p.slice(0, CreatorPalette.shown_count(p, w.colour_counts(edit.layer)))


func colour() -> int:
	return edit.colour


func set_colour(c: int) -> void:
	if not _is_colour(c):
		return
	edit.colour = c
	edit.picking = false
	edit.erase = false
	colours[edit.layer] = c
	changed.emit()


## Colour `c` of the current layer becomes `srgb`.
func edit_colour(c: int, srgb: Color) -> void:
	if project.source == null or not _is_colour(c):
		return
	project.source.world.set_colour(edit.layer, c, Color(srgb, 1.0))
	project.edited_layer(edit.layer)  # the palette lives in the layer's file; the world marks its bricks


func colour_kind(c: int) -> CreatorPalette.Kind:
	return CreatorPalette.kind_of(entry(edit.layer), c) if project.source else CreatorPalette.Kind.SOLID


func set_colour_kind(c: int, kind: CreatorPalette.Kind) -> void:
	if project.source and colour_kind(c) != kind:
		_change_entry(edit.layer, func(e: Dictionary) -> void: CreatorPalette.set_kind(e, c, kind))


## Cubes of colour `c` in the current layer.
func colour_cubes(c: int) -> int:
	return project.source.world.colour_counts(edit.layer)[c] if project.source and _is_colour(c) else 0


static func _is_colour(c: int) -> bool:
	return c >= 1 and c <= Contract.MAX_VOX_COLOURS
