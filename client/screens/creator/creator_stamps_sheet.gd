class_name CreatorStampsSheet
extends Sheet
## The Stamps sheet (0.4.0 M23.12, docs/creating.md): the ready-made
## models (trees, plants and rocks, seats and tables, lamps and fences,
## crates and things, building parts) and the ones saved from a selection
## ("Saved by you"), each a picture to pick, with a search. Picking one
## closes the sheet; taps in the world then write it into the layer.

signal picked(name: String)
signal remove_requested(name: String)

const SIDE_DP := 360.0

var search: TextField
var tabs: TabRow
var grid: TileGrid
var empty: EmptyState
var remove_saved: Button
var _stamps: CreatorStamps
var _category := ""
var _chosen := ""


func _init() -> void:
	super()
	name = "StampsSheet"
	title = tr("Stamps")
	side_width = SIDE_DP
	sheet_fraction = 0.7
	search = TextField.new()
	search.placeholder = tr("Search stamps")
	search.leading_icon = &"search"
	search.name = "Search"
	search.text_changed.connect(func(_t: String) -> void: _fill())
	tabs = TabRow.make([tr("All")], 0)
	tabs.name = "Categories"
	tabs.tab_changed.connect(func(i: int) -> void:
		_category = "" if i == 0 or _stamps == null else String(_stamps.categories[i - 1].name)
		_fill())
	grid = TileGrid.new()
	grid.name = "Grid"
	grid.chosen.connect(func(id: StringName) -> void:
		picked.emit(String(id))
		close())
	empty = EmptyState.make(&"search-x", tr("No stamps match"), tr("Try another word."))
	empty.visible = false
	remove_saved = B.named(B.button(tr("Delete this saved stamp"), &"plain", func() -> void:
		remove_requested.emit(_chosen), &"danger"), "RemoveSaved") as Button
	remove_saved.icon = Ui.icon(&"trash-2", 18)
	remove_saved.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	B.add(add_scroll_body([search, tabs]), [grid, empty, remove_saved])


## Shows `stamps`, `chosen` ringed (call before opening).
func show_stamps(stamps: CreatorStamps, chosen: String) -> void:
	_stamps = stamps
	_chosen = chosen
	tabs.set_tab_count(stamps.categories.size() + 1)
	for i in stamps.categories.size():
		tabs.set_tab(i + 1, tr(String(stamps.categories[i].title)))
	_fill()


func _fill() -> void:
	grid.clear()
	if _stamps == null:
		return
	var found := _stamps.find(_category, search.text)
	empty.visible = found.is_empty()
	for e in found:
		var t := Tile.make(StringName(e.name), tr(String(e.title)), tr("Saved") if e.get("user", false) else "",
			_stamps.picture(e.name))
		t.name = "Stamp_" + String(e.name)
		t.tinted = false
		grid.add_tile(t)
	grid.selected_id = StringName(_chosen)
	remove_saved.visible = bool(_stamps.entry(_chosen).get("user", false))
