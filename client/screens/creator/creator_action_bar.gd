class_name CreatorActionBar
extends WorldPanel
## The Select, Pieces and Stamps tools' buttons over the world, top left
## (docs/creating.md), where the block tools have their shapes
## (CreatorToolBar):
##
## - Select with cubes selected: Turn, Raise, Lower, Copy, Paste, Save as
##   a stamp, Delete and Done; with nothing selected, Paste.
## - Pieces: Add a piece (the Pieces sheet); with a piece selected also
##   Turn, Raise, Lower, Copy, Delete and, on a phone, Settings (the
##   inspector's sheet).
## - Game: the same for its pieces; on a phone Settings opens the Game panel
##   while no piece is selected.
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
var grid: GridContainer
var _compact := false


func _init(m: CreatorModel) -> void:
	super()
	name = "ActionBar"
	add_piece = _setup(IconButton.make(&"plus", tr("Add a piece"), add_piece_pressed.emit, tr("Add a piece")), "AddPiece")
	stamp = _setup(IconButton.make(&"stamp", tr("Choose a stamp"), choose_stamp_pressed.emit, tr("Choose a stamp")), "Stamp")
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
	grid = B.spacing(B.grid(1, [add_piece, stamp, turn, raise, lower, copy, paste, save_stamp, delete, settings, done]),
		&"xs") as GridContainer
	add_child(grid)


func _setup(b: IconButton, node_name: String) -> IconButton:
	b.name = node_name
	b.size_dp = BUTTON_DP
	return b


func arrange(compact: bool) -> void:
	_compact = compact


## One row in `room` px of width, or as many rows as the buttons need (a
## phone held upright has no room for all nine side by side).
func fit(room: float) -> void:
	var shown := grid.get_children().filter(func(c: Control) -> bool: return c.visible)
	grid.columns = maxi(shown.size(), 1)
	while grid.columns > 1 and get_combined_minimum_size().x > room:
		grid.columns -= 1
	tall = grid.columns < shown.size()


func show_state(m: CreatorModel) -> void:
	var t := m.tools.tool
	visible = m.is_ready() and (m.tools.picks_pieces() or t == CreatorTools.Tool.STAMPS)
	var piece := m.tools.selected_piece() != ""
	var cubes := t == CreatorTools.Tool.SELECT and m.tools.select.has_selection() and not piece
	var fixed := piece and m.tools.pieces != null and m.tools.pieces.is_fixed(m.tools.selected_piece())
	var game := t == CreatorTools.Tool.GAME
	add_piece.visible = t == CreatorTools.Tool.PIECES or (game and m.tools.game.is_on())
	add_piece.label_shown = not _compact and not piece
	stamp.visible = t == CreatorTools.Tool.STAMPS
	stamp.label = m.tools.stamps().entry(m.tools.stamp_name).get("title", tr("Choose a stamp"))
	stamp.label_shown = not _compact
	if m.tools.stamp_name != "":
		B.data(stamp)
	turn.visible = piece or cubes or t == CreatorTools.Tool.STAMPS
	raise.visible = piece or cubes
	lower.visible = piece or cubes
	copy.visible = (piece and not fixed) or cubes
	paste.visible = t == CreatorTools.Tool.SELECT and not piece and not m.tools.select.clipboard.is_empty()
	save_stamp.visible = cubes
	delete.visible = (piece and not fixed) or cubes
	settings.visible = (piece or game) and _compact
	done.visible = piece or cubes
	# Select with nothing selected and nothing to paste: no empty pill.
	visible = visible and _row_shows_any()


func _row_shows_any() -> bool:
	for b: IconButton in [add_piece, stamp, turn, raise, lower, copy, paste, save_stamp, delete, settings, done]:
		if b.visible:
			return true
	return false
