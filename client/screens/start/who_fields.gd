class_name WhoFields
extends VBoxContainer
## A name and a pick of the built-in avatars (Newcomer.fields), for the start
## page's welcome and a browser's "Who is visiting?" (`small`: the avatars in one
## short row, without names).

## Enter in the name.
signal submitted

var name_field: TextField
var avatars: TileGrid

var _small := false


func _init(small := false) -> void:
	_small = small
	name = "Who"
	name_field = B.named(TextField.new(), "Name")
	name_field.label_text = "Your name"
	name_field.placeholder = "Guest"
	name_field.edit.max_length = Newcomer.NAME_CHARS
	name_field.edit.accessibility_name = "Your name"
	name_field.submitted.connect(func(_text: String) -> void: submitted.emit())
	avatars = B.named(TileGrid.new(), "Avatars") as TileGrid
	B.add(B.spacing(self, &""), [name_field, avatars])


func fill(who: Dictionary) -> void:
	if not name_field.edit.has_focus():  # never under the person's typing
		name_field.text = who.name
	if avatars.tiles().is_empty():
		for a: Dictionary in who.avatars:
			avatars.add_tile(B.data(Tile.face(a.id, a.name, a.portrait) if _small
				else Tile.make(a.id, a.name, "", a.portrait)) as Tile)
	if avatars.selected_id == &"":
		avatars.selected_id = who.avatar
