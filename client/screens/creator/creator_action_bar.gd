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
	turn = _setup(IconButton.make(&"rotate-cw", B.shortcut_tip(tr("Turn"), "R"), m.tools.turn_thing), "Turn")
	raise = _setup(IconButton.make(&"arrow-up", tr("Raise"), func() -> void: m.tools.raise_thing(1)), "Raise")
	lower = _setup(IconButton.make(&"arrow-down", tr("Lower"), func() -> void: m.tools.raise_thing(-1)), "Lower")
	copy = _setup(IconButton.make(&"copy", B.shortcut_tip(tr("Copy"), "Ctrl+C"), m.tools.copy_selection), "Copy")
	paste = _setup(IconButton.make(&"clipboard-paste", B.shortcut_tip(tr("Paste"), "Ctrl+V"), func() -> void: m.tools.paste()), "Paste")
	save_stamp = _setup(IconButton.make(&"save", tr("Save as a stamp"), save_stamp_pressed.emit), "SaveStamp")
	delete = _setup(IconButton.make(&"trash-2", B.shortcut_tip(tr("Delete"), "Delete"), m.tools.delete_thing), "Delete")
	delete.set_look(&"plain", &"danger")
	settings = _setup(IconButton.make(&"settings", tr("Settings"), settings_pressed.emit), "Settings")
	done = _setup(IconButton.make(&"x", tr("Done"), m.tools.deselect), "Done")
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
	var t := m.tools.tool
	visible = m.is_ready() and t in [CreatorTools.Tool.SELECT, CreatorTools.Tool.PIECES, CreatorTools.Tool.STAMPS]
	var piece := m.tools.selected_piece() != ""
	var cubes := t == CreatorTools.Tool.SELECT and m.tools.select.has_selection() and not piece
	var fixed := piece and m.tools.pieces != null and m.tools.pieces.is_fixed(m.tools.selected_piece())
	add_piece.visible = t == CreatorTools.Tool.PIECES
	add_piece.text = "" if _compact or piece else String(add_piece.get_meta(&"label"))
	stamp.visible = t == CreatorTools.Tool.STAMPS
	stamp.text = "" if _compact else (m.tools.stamps().entry(m.tools.stamp_name).get("title", tr("Choose a stamp")) as String)
	if m.tools.stamp_name != "":
		B.data(stamp)
	turn.visible = piece or cubes or t == CreatorTools.Tool.STAMPS
	raise.visible = piece or cubes
	lower.visible = piece or cubes
	copy.visible = (piece and not fixed) or cubes
	paste.visible = t == CreatorTools.Tool.SELECT and not piece and not m.tools.select.clipboard.is_empty()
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
