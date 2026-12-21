class_name CreatorActionBar
extends PanelContainer
## The Select, Pieces and Stamps tools' buttons over the world, top left
## (0.4.0 M23-C, docs/creating.md), where the block tools have their shapes
## (CreatorToolBar):
##
## - Select with cubes selected: Turn, Raise, Lower, Copy, Paste, Save as
##   a stamp, Delete and Done; with nothing selected, Paste.
## - Pieces: Add a piece (the Pieces sheet); with a piece selected also
##   Turn, Raise, Lower, Copy, Delete and, on a phone, Settings (the
##   inspector's sheet).
## - Stamps: the stamp in use (opens the Stamps sheet) and Turn.

signal add_piece_pressed
signal choose_stamp_pressed
signal save_stamp_pressed
signal settings_pressed

const BUTTON_DP := 40.0

var add_piece: IconButton
var stamp: IconButton
var turn: IconButton
var raise: IconButton
var lower: IconButton
var copy: IconButton
var paste: IconButton
var save_stamp: IconButton
var delete: IconButton
var settings: IconButton
var done: IconButton
var _compact := false


func _init(m: CreatorModel) -> void:
	name = "ActionBar"
	theme_type_variation = &"ScrimChip"
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_piece = _setup(IconButton.make(&"plus", tr("Add a piece"), add_piece_pressed.emit), "AddPiece", true)
	stamp = _setup(IconButton.make(&"stamp", tr("Choose a stamp"), choose_stamp_pressed.emit), "Stamp", true)
	turn = _setup(IconButton.make(&"rotate-cw", B.shortcut_tip(tr("Turn"), "R"), m.turn_thing), "Turn")
	raise = _setup(IconButton.make(&"arrow-up", tr("Raise"), func() -> void: m.raise_thing(1)), "Raise")
	lower = _setup(IconButton.make(&"arrow-down", tr("Lower"), func() -> void: m.raise_thing(-1)), "Lower")
	copy = _setup(IconButton.make(&"copy", B.shortcut_tip(tr("Copy"), "Ctrl+C"), m.copy_selection), "Copy")
	paste = _setup(IconButton.make(&"clipboard-paste", B.shortcut_tip(tr("Paste"), "Ctrl+V"), func() -> void: m.paste()), "Paste")
	save_stamp = _setup(IconButton.make(&"save", tr("Save as a stamp"), save_stamp_pressed.emit), "SaveStamp")
	delete = _setup(IconButton.make(&"trash-2", B.shortcut_tip(tr("Delete"), "Delete"), m.delete_thing), "Delete")
	delete.set_look(&"plain", &"danger")
	settings = _setup(IconButton.make(&"settings", tr("Settings"), settings_pressed.emit), "Settings")
	done = _setup(IconButton.make(&"x", tr("Done"), m.deselect), "Done")
	add_child(B.hbox(&"xs", [add_piece, stamp, turn, raise, lower, copy, paste, save_stamp, delete, settings, done]))


func _setup(b: IconButton, node_name: String, labelled := false) -> IconButton:
	b.name = node_name
	b.size_dp = BUTTON_DP
	if labelled:
		b.set_meta(&"label", b.tooltip_text)
	return b


func arrange(compact: bool) -> void:
	_compact = compact


func show_state(m: CreatorModel) -> void:
	var t := m.tool
	visible = m.is_ready() and t in [CreatorModel.Tool.SELECT, CreatorModel.Tool.PIECES, CreatorModel.Tool.STAMPS]
	var piece := m.selected_piece() != ""
	var cubes := t == CreatorModel.Tool.SELECT and m.select.has_selection() and not piece
	var fixed := piece and m.pieces != null and m.pieces.is_fixed(m.selected_piece())
	add_piece.visible = t == CreatorModel.Tool.PIECES
	add_piece.text = "" if _compact or piece else String(add_piece.get_meta(&"label"))
	stamp.visible = t == CreatorModel.Tool.STAMPS
	stamp.text = "" if _compact else (m.stamps().entry(m.stamp_name).get("title", tr("Choose a stamp")) as String)
	if m.stamp_name != "":
		B.data(stamp)
	turn.visible = piece or cubes or t == CreatorModel.Tool.STAMPS
	raise.visible = piece or cubes
	lower.visible = piece or cubes
	copy.visible = (piece and not fixed) or cubes
	paste.visible = t == CreatorModel.Tool.SELECT and not piece and not m.select.clipboard.is_empty()
	save_stamp.visible = cubes
	delete.visible = (piece and not fixed) or cubes
	settings.visible = piece and _compact
	done.visible = piece or cubes
	# Select with nothing selected and nothing to paste: no empty pill.
	visible = visible and _row_shows_any()


func _row_shows_any() -> bool:
	for b: IconButton in [add_piece, stamp, turn, raise, lower, copy, paste, save_stamp, delete, settings, done]:
		if b.visible:
			return true
	return false
