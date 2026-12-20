class_name CreatorDialogs
extends RefCounted
## The editor's dialogs and sheets (0.4.0 M23-B/C): rename the space, add
## a layer (its name and cube size), delete a layer (asking first when it
## has cubes), the Pieces and Stamps sheets, save a selection as a stamp and
## rename a piece. CreatorScreen adds the sheets to itself (sheets()).

var model: CreatorModel
var pieces_sheet := CreatorPiecesSheet.new()
var stamps_sheet := CreatorStampsSheet.new()


func _init(m: CreatorModel) -> void:
	model = m
	pieces_sheet.picked.connect(m.add_piece)
	stamps_sheet.picked.connect(m.choose_stamp)
	stamps_sheet.remove_requested.connect(func(name: String) -> void:
		m.stamps().remove_saved(name)
		stamps_sheet.show_stamps(m.stamps(), m.stamp_name))


func sheets() -> Array[Sheet]:
	return [pieces_sheet, stamps_sheet]


## Opens the Pieces sheet: beside the rail, or from the bottom on an
## upright phone.
func open_pieces(compact: bool) -> void:
	pieces_sheet.edge = _edge(pieces_sheet, compact)
	pieces_sheet.show_library(model.pieces.lib if model.pieces else CreatorLibrary.shared())
	pieces_sheet.open()


func open_stamps(compact: bool) -> void:
	stamps_sheet.edge = _edge(stamps_sheet, compact)
	stamps_sheet.show_stamps(model.stamps(), model.stamp_name)
	stamps_sheet.open()


## A sideways phone is too short for a list from the bottom.
static func _edge(sheet: Sheet, compact: bool) -> Sheet.Edge:
	var area := sheet.get_viewport_rect().size if sheet.is_inside_tree() else Vector2.ONE
	return Sheet.Edge.BOTTOM if compact and area.y > area.x else Sheet.Edge.LEFT


## Pieces and Stamps on the rail: the first press picks the tool; pressing
## again (or a first Stamps with no stamp chosen yet) opens its sheet.
func tool_sheet(t: CreatorModel.Tool, compact: bool) -> void:
	var m := model
	var open := m.tool == t or (t == CreatorModel.Tool.STAMPS and m.stamp_name == "")
	m.set_tool(t)
	if open and t == CreatorModel.Tool.PIECES:
		open_pieces(compact)
	elif open:
		open_stamps(compact)


func save_stamp() -> void:
	var m := model
	var d := Dialog.make(tr("Save as a stamp"), tr("It joins your stamps, ready to place in any space."))
	d.add_field("", "", tr("Name, for example my tree"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Save"), Dialog.Style.ACCENT)
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if id == &"save":
			var why := m.save_stamp(text if text.strip_edges() != "" else tr("My stamp"))
			Snackbar.say(why if why != "" else tr("Saved to your stamps"), "", Callable(), Snackbar.SHORT))
	d.open()


func rename_piece() -> void:
	var m := model
	var d := Dialog.make(tr("Rename the piece"), tr("Letters, digits and _: other pieces use the name to find it."))
	d.add_field("", m.selected_piece(), tr("Name"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Rename"), Dialog.Style.ACCENT)
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if id == &"save":
			var why := m.piece_tool.rename(text)
			if why != "":
				Snackbar.say(why))
	d.open()


func rename() -> void:
	var m := model
	var d := Dialog.make(tr("Rename the space"))
	d.add_field("", m.title, tr("Title"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Save"), Dialog.Style.ACCENT)
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if id == &"save":
			m.rename(text))
	d.open()


func add_layer() -> void:
	var m := model
	var d := Dialog.make(tr("Add a layer"), tr("Pick its cube size: small cubes for detail, big ones for hills."))
	var field := d.add_field(tr("Name"), "", tr("For example trees"))
	for v: float in CreatorModel.CUBE_SIZES:
		d.add_action(StringName(str(v)), tr("%s m") % String.num(v), Dialog.Style.ACCENT if v == 0.25 else Dialog.Style.NORMAL)
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if String(id).is_valid_float():
			var e := m.add_layer(text if text != "" else field.text, float(String(id)))
			if e != "":
				Snackbar.say(e))
	d.open()


func delete_layer() -> void:
	var m := model
	var l: Dictionary = m.layers()[m.layer()]
	if int(l.cubes) == 0:
		m.remove_layer(m.layer())
		return
	var d := Dialog.confirm(tr("Delete %s?") % l.name, tr("Its %s cubes go too, and Undo can't bring them back.")
		% String.num_int64(l.cubes), tr("Delete"), Dialog.Style.DANGER)
	d.chosen.connect(func(id: StringName, _t: String) -> void:
		if id != Dialog.CANCEL:
			m.remove_layer(m.layer()))
	d.open()
