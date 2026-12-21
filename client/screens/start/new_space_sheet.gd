class_name NewSpaceSheet
extends Sheet
## New space (0.4.0 M23.6, mockup "StartCreate"): pick a template (a
## picture, its name and a line each, two to a row), give the space a
## title, and Create opens the editor on it.

signal create_pressed(title: String, template: String)

const PICTURE_DP := 72.0
const SIDE_DP := 420.0
const COLUMNS := 2

var grid: GridContainer
var title_field: TextField
var create: Button
var _template := "garden"
var _tiles := {}  # name -> Card


func _init() -> void:
	super()
	name = "NewSpace"
	title = tr("New space")
	side_width = SIDE_DP
	sheet_fraction = 0.9
	use_scrim = true
	grid = B.named(B.grid(COLUMNS), "Templates") as GridContainer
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
	for c in grid.get_children():
		grid.remove_child(c)
		c.queue_free()
	_tiles.clear()
	for t: Dictionary in items:
		grid.add_child(_tile(t))
	_pick("garden" if _tiles.has("garden") else String(items[0].name) if not items.is_empty() else "")
	title_field.text = ""


func _tile(t: Dictionary) -> Card:
	var pic := B.named(Thumbnail.new(), "Picture") as Thumbnail
	pic.texture = t.picture
	pic.custom_minimum_size = Vector2(0.0, Ui.dp(PICTURE_DP))
	var name_label := Text.body(tr(t.title))
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var line := Text.caption(tr(t.line))
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var box := B.vbox(&"xxs", [pic, name_label, line])
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c: Control in [pic, name_label, line]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var card := Card.new()
	card.name = String(t.name).capitalize()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_child(B.pad(&"md", box))
	var n: String = t.name
	card.pressed.connect(func() -> void: _pick(n))
	_tiles[n] = card
	return card


func _pick(template: String) -> void:
	_template = template
	for n: String in _tiles:
		(_tiles[n] as Card).theme_type_variation = ThemeBuilder.surface_type(&"accent") if n == template else &"Card"


func _create() -> void:
	if _template != "":
		create_pressed.emit(title_field.text, _template)
