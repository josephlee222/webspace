class_name CreatorDialogs
extends RefCounted
## The editor's dialogs and sheets: rename the space, add a layer (its name and
## cube size), delete a layer (asking first when it has cubes), the Pieces and
## Stamps sheets, save a selection as a stamp and rename a piece. CreatorScreen
## adds the sheets to itself (sheets()).

## The Pieces sheet's Make it a game.
signal game_wanted

var model: CreatorModel
var pieces_sheet := CreatorPiecesSheet.new()
var stamps_sheet := CreatorStampsSheet.new()


func _init(m: CreatorModel) -> void:
	model = m
	pieces_sheet.picked.connect(m.tools.add_piece)
	pieces_sheet.game_wanted.connect(func() -> void: game_wanted.emit())
	stamps_sheet.picked.connect(m.tools.choose_stamp)
	stamps_sheet.remove_requested.connect(func(name: String) -> void:
		m.tools.stamps().remove_saved(name)
		stamps_sheet.show_stamps(m.tools.stamps(), m.tools.stamp_name))


func sheets() -> Array[Sheet]:
	return [pieces_sheet, stamps_sheet]


## Opens the Pieces sheet: beside the rail, or from the bottom on an
## upright phone.
func open_pieces(compact: bool) -> void:
	pieces_sheet.edge = _edge(pieces_sheet, compact)
	var pieces := model.tools.pieces
	pieces_sheet.show_library(pieces.lib if pieces else CreatorLibrary.shared(), pieces != null and pieces.has_game(),
		"games" if model.tools.tool == CreatorTools.Tool.GAME else "")
	pieces_sheet.open()


func open_stamps(compact: bool) -> void:
	stamps_sheet.edge = _edge(stamps_sheet, compact)
	stamps_sheet.show_stamps(model.tools.stamps(), model.tools.stamp_name)
	stamps_sheet.open()


## A sideways phone is too short for a list from the bottom.
static func _edge(sheet: Sheet, compact: bool) -> Sheet.Edge:
	var area := sheet.get_viewport_rect().size if sheet.is_inside_tree() else Vector2.ONE
	return Sheet.Edge.BOTTOM if compact and area.y > area.x else Sheet.Edge.LEFT


## Pieces and Stamps on the rail: the first press picks the tool; pressing
## again (or a first Stamps with no stamp chosen yet) opens its sheet.
func tool_sheet(t: CreatorTools.Tool, compact: bool) -> void:
	var m := model
	var open := m.tools.tool == t or (t == CreatorTools.Tool.STAMPS and m.tools.stamp_name == "")
	m.tools.set_tool(t)
	if open and t == CreatorTools.Tool.PIECES:
		open_pieces(compact)
	elif open:
		open_stamps(compact)


func save_stamp() -> void:
	var m := model
	var d := Dialog.make(tr("Save as a stamp"), tr("It joins your stamps, ready to place in any space."))
	d.add_field("", "", tr("Name, for example my tree"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Save"), &"accent")
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if id == &"save":
			var why := m.tools.save_stamp(text if text.strip_edges() != "" else tr("My stamp"))
			Snackbar.say(why if why != "" else tr("Saved to your stamps"), "", Callable(), Snackbar.SHORT))
	d.open()


func rename_piece() -> void:
	var m := model
	var d := Dialog.make(tr("Rename the piece"), tr("Letters, digits and _: other pieces use the name to find it."))
	d.add_field("", m.tools.selected_piece(), tr("Name"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Rename"), &"accent")
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if id == &"save":
			var why := m.tools.piece_tool.rename(text)
			if why != "":
				Snackbar.say(why))
	d.open()


func rename_game() -> void:
	var game := model.tools.game
	var d := Dialog.make(tr("Rename the game"))
	var field := d.add_field("", String(game.value("title")), tr("Name"))
	field.edit.max_length = Contract.MAX_GAME_TITLE
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Rename"), &"accent")
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if id == &"save":
			game.set_value("title", text.strip_edges()))
	d.open()


func rename() -> void:
	var m := model
	var d := Dialog.make(tr("Rename the space"))
	d.add_field("", m.project.title, tr("Title"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Save"), &"accent")
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if id == &"save":
			m.project.rename(text))
	d.open()


func add_layer() -> void:
	var m := model
	var d := Dialog.make(tr("Add a layer"), tr("Pick its cube size: small cubes for detail, big ones for hills."))
	var field := d.add_field(tr("Name"), "", tr("For example trees"))
	for v: float in CreatorLayers.CUBE_SIZES:
		d.add_action(StringName(str(v)), tr("%s m") % Text.number(v), &"accent" if v == 0.25 else &"neutral")
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if String(id).is_valid_float():
			var e := m.layers.add(text if text != "" else field.text, float(String(id)))
			if e != "":
				Snackbar.say(e))
	d.open()


func delete_layer() -> void:
	var m := model
	var l: Dictionary = m.layers.list()[m.layers.current()]
	if int(l.cubes) == 0:
		m.layers.remove(m.layers.current())
		return
	var d := Dialog.confirm(tr("Delete %s?") % l.name, tr("Its %s cubes go too, and Undo can't bring them back.")
		% String.num_int64(l.cubes), tr("Delete"), &"danger")
	d.chosen.connect(func(id: StringName, _t: String) -> void:
		if id != Dialog.CANCEL:
			m.layers.remove(m.layers.current()))
	d.open()
