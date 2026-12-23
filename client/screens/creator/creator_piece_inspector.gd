class_name CreatorPieceInspector
extends VBoxContainer
## The inspector for the selected piece: its kind and name (Rename), what it
## is, Show me, Turn, Copy and Delete, then a control for each of its
## template's settings (CreatorParamFields) and its When/Then lines. It takes
## the place of the layer inspector while a piece is selected: docked on the
## right on desktop, in the sheet on a phone.
##
## Typing saves as you go (CreatorPieceTool merges it into one undo step);
## the controls are built again only when another piece is picked or the
## settings change from outside (undo, a tap that set a place).

signal rename_pressed

var model: CreatorModel
var fields: CreatorParamFields
var icon: IconImage
var kind_label: Label
var name_label: Label
var summary: Label
var show_me: IconButton
var turn: IconButton
var copy: IconButton
var delete: IconButton
var settings_box: VBoxContainer
var picking_note: Label
var _piece := ""
var _shown := ""  # the settings as the controls show them (JSON)
var _rebuild_wanted := false


func _init(m: CreatorModel) -> void:
	name = "PieceInspector"
	B.spacing(self, &"2xl")
	model = m
	fields = CreatorParamFields.new(m)
	fields.rebuild = func() -> void: _rebuild_wanted = true
	icon = IconImage.of(&"puzzle", 28, &"accent")
	kind_label = Text.caption("")
	name_label = B.data(Text.title("")) as Label
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var rename := IconButton.make(&"pencil", tr("Rename"), func() -> void: rename_pressed.emit())
	rename.name = "Rename"
	var head := B.hbox(&"", [icon, B.expand(B.vbox(&"xxs", [kind_label, name_label])), rename])
	summary = Text.wrapped("", &"caption")
	show_me = IconButton.make(&"search", tr("Show me"), m.frame_piece, tr("Show me"))
	turn = IconButton.make(&"rotate-cw", B.shortcut_tip(tr("Turn"), "R"), func() -> void: m.tools.piece_tool.turn(1), tr("Turn"))
	copy = IconButton.make(&"copy", B.shortcut_tip(tr("Copy"), "Ctrl+C"), m.tools.piece_tool.duplicate_selected, tr("Copy"))
	delete = IconButton.make(&"trash-2", B.shortcut_tip(tr("Delete"), "Delete"), m.tools.piece_tool.remove_selected, tr("Delete"))
	delete.set_look(&"plain", &"danger")
	var actions := B.wrap_row(&"xs", [show_me, turn, copy, delete])
	actions.name = "Actions"
	picking_note = Text.wrapped(tr("Tap in the world where it goes."))
	picking_note.name = "PickingNote"
	settings_box = B.named(B.vbox(&""), "Settings") as VBoxContainer
	B.add(self, [head, summary, actions, picking_note, settings_box])


func show_state(m: CreatorModel) -> void:
	var piece := m.tools.selected_piece()
	var pieces := m.tools.pieces
	if piece == "" or pieces == null:
		return
	var kind := pieces.kind_of(piece)
	var t := pieces.lib.template(kind)
	icon.icon_name = CreatorLibrary.icon_of(t)
	kind_label.text = tr(String(t.get("title", kind)))
	name_label.text = pieces.label(piece)
	summary.text = tr(String(t.get("summary", ""))) if not pieces.is_fixed(piece) \
		else tr("Where visitors arrive when they come to the space.")
	delete.disabled = pieces.is_fixed(piece)
	copy.disabled = pieces.is_fixed(piece)
	picking_note.visible = not m.tools.piece_tool.point_pick.is_empty()
	var settings := pieces.settings(piece)
	var now := JSON.stringify(settings)
	if piece != _piece or now != _shown or _rebuild_wanted:
		_build(m, piece, kind, settings)
		_shown = now


func _build(m: CreatorModel, piece: String, kind: String, settings: Dictionary) -> void:
	_piece = piece
	_rebuild_wanted = false
	for c in settings_box.get_children():
		settings_box.remove_child(c)
		c.queue_free()
	var params: Array = m.tools.pieces.lib.params(kind) if not m.tools.pieces.is_fixed(piece) else \
		[{name = "title", type = "text", title = "Title", max_length = 48, default = ""}]
	for p: Dictionary in params:
		var key := String(p.name)
		var c := fields.field(p, settings.get(key, p.get("default")), func(v: Variant) -> void:
			m.tools.piece_tool.set_setting(key, v)
			_shown = JSON.stringify(m.tools.pieces.settings(piece)))
		settings_box.add_child(c)
