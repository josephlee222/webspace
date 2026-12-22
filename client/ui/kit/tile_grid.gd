class_name TileGrid
extends FitGrid
## A grid of Tiles to pick one from: avatars in Settings, the avatar picker, in
## as many columns as fit (FitGrid); the chosen tile gets an accent ring. Keys
## and gamepads move between tiles.
##
##     var grid := TileGrid.new()
##     grid.add_tile(Tile.make(&"robot", "Robot", "Default"))
##     grid.add_add_tile("Import avatar", "A .vrm or .glb file")
##     grid.chosen.connect(_on_avatar)

## A tile was picked (by tap, click, Enter or gamepad A).
signal chosen(id: StringName)
## The dashed "add" tile was pressed.
signal add_pressed

## The chosen tile's id (&"" for none). Setting it moves the ring only.
var selected_id := &"":
	set(v):
		selected_id = v
		for t in tiles():
			t.selected = t.id == v
## The dashed "add" tile, once add_add_tile made it.
var add_button: Button


func _least_cell() -> float:
	return Ui.dp(Tile.MIN_WIDTH_DP) if tiles().is_empty() else 0.0  # tiles bring their own


func _placed(cells: Array[Control]) -> void:
	_link_focus(cells)


## Arrows and the D-pad walk the tiles in reading order and by rows; Godot's
## nearest-in-direction search skipped tiles beside a wide field above.
## Edges keep the search, so focus leaves the grid on every side.
func _link_focus(cells: Array[Control]) -> void:
	var n := cells.size()
	for i in n:
		var c := cells[i]
		c.focus_neighbor_left = c.get_path_to(cells[i - 1]) if i > 0 else NodePath()
		c.focus_neighbor_right = c.get_path_to(cells[i + 1]) if i < n - 1 else NodePath()
		c.focus_neighbor_top = c.get_path_to(cells[i - columns]) if i >= columns else NodePath()
		c.focus_neighbor_bottom = c.get_path_to(cells[i + columns]) if i + columns < n else NodePath()


func add_tile(t: Tile) -> Tile:
	t.selected = t.id == selected_id
	t.pressed.connect(func() -> void: choose(t.id))
	add_child(t)
	if add_button:
		move_child(add_button, -1)  # the add tile stays last
	return t


## A dashed tile that emits `add_pressed`; `hint` is its tooltip.
func add_add_tile(text: String, hint := "") -> Button:
	if add_button == null:
		add_button = B.named(B.button(text, &"dashed", add_pressed.emit, &"neutral", hint), "Add")
		B.icon(add_button, &"plus", 20.0)
		add_button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		add_button.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		add_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(add_button)
	add_button.text = text
	add_button.tooltip_text = hint
	return add_button


func tiles() -> Array[Tile]:
	var out: Array[Tile] = []
	for c in get_children():
		if c is Tile:
			out.append(c)
	return out


func tile(id: StringName) -> Tile:
	for t in tiles():
		if t.id == id:
			return t
	return null


## Picks `id` as if its tile was pressed.
func choose(id: StringName) -> void:
	selected_id = id
	chosen.emit(id)


func clear() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	add_button = null
