class_name NewSpaceSheet
extends Sheet
## New space (0.4.0 M23.6, mockup "StartCreate"): pick a template (a
## card tile each in a TileGrid: picture, name and a line, two to a row on
## the side panel), give the space a title, and Create opens the editor on
## it.

signal create_pressed(title: String, template: String)

const SIDE_DP := 420.0

var grid: TileGrid
var title_field: TextField
var create: Button


func _init() -> void:
	super()
	name = "NewSpace"
	title = tr("New space")
	side_width = SIDE_DP
	sheet_fraction = 0.9
	use_scrim = true
	grid = B.named(TileGrid.new(), "Templates") as TileGrid
	title_field = B.named(TextField.new(), "TitleField") as TextField
	title_field.label_text = tr("Title")
	title_field.placeholder = tr("My space")
	title_field.submitted.connect(func(_t: String) -> void: _create())
	create = B.named(B.button(tr("Create and open the editor"), &"filled", _create, &"accent"), "Create") as Button
	create.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	B.add(content, [grid, title_field])
	footer.add_child(create)
	fit_to = grid


## Fills the grid from StartModel.templates(); Garden starts picked.
func show_templates(items: Array) -> void:
	grid.clear()
	for t: Dictionary in items:
		var tile := Tile.card(StringName(t.name), t.title, t.line, t.picture)
		tile.name = String(t.name).capitalize()
		grid.add_tile(tile)
	var first := &"garden" if grid.tile(&"garden") else (StringName(items[0].name) if not items.is_empty() else &"")
	grid.selected_id = first
	title_field.text = ""


## The template picked ("" for none).
func template() -> String:
	return String(grid.selected_id)


func _create() -> void:
	if template() != "":
		create_pressed.emit(title_field.text, template())
