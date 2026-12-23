class_name CreatorPiecesSheet
extends Sheet
## The Pieces sheet: every piece of the library by category (Arrive and leave,
## Signs, Light and sound, People, Buttons and doors, Games), with a search;
## each row says what the piece is. Picking one closes the sheet and the next
## tap in the world places it. Beside the rail on desktop, a bottom sheet on a
## phone.

signal picked(kind: String)
## Make this space a game: the pieces that need one come after that.
signal game_wanted

const SIDE_DP := 340.0

var search: TextField
var tabs: TabRow
var list: VBoxContainer
var empty: EmptyState
var game_note: Banner
var _lib: CreatorLibrary
var _category := ""
var _with_game := false


func _init() -> void:
	super()
	name = "PiecesSheet"
	title = tr("Add a piece")
	side_width = SIDE_DP
	sheet_fraction = 0.7
	search = TextField.new()
	search.placeholder = tr("Search pieces")
	search.leading_icon = &"search"
	search.name = "Search"
	search.text_changed.connect(func(_t: String) -> void: _fill())
	var names: Array = [tr("All")]
	for c in CreatorLibrary.CATEGORIES:
		names.append(tr(String(c.title)))
	tabs = TabRow.make(names, 0)
	tabs.name = "Categories"
	tabs.tab_changed.connect(func(i: int) -> void:
		_category = "" if i == 0 else String(CreatorLibrary.CATEGORIES[i - 1].name)
		_fill())
	list = B.named(B.vbox(&"xs"), "List") as VBoxContainer
	empty = EmptyState.make(&"search-x", tr("No pieces match"), tr("Try another word."))
	empty.visible = false
	game_note = B.named(Banner.make(&"accent", tr("Pick-ups and round boards are for games with rounds and points."),
		tr("Make it a game")), "GameNote") as Banner
	game_note.action_pressed.connect(func() -> void:
		close()
		game_wanted.emit())
	B.add(add_scroll_body([search, tabs]), [list, empty, game_note])


## Lists `lib`'s pieces (call before opening); the ones for a game only when
## the space has one. `category` shows that one's pieces.
func show_library(lib: CreatorLibrary, with_game: bool, category := "") -> void:
	_lib = lib
	_with_game = with_game
	if category != "":
		_category = category
		tabs.index = CreatorLibrary.CATEGORIES.find_custom(func(c: Dictionary) -> bool: return c.name == category) + 1
	_fill()


func _fill() -> void:
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	if _lib == null:
		return
	var kinds := _lib.kinds(_category, search.text, _with_game)
	empty.visible = kinds.is_empty()
	game_note.visible = not _with_game and _category == "games"
	for kind in kinds:
		var t := _lib.template(kind)
		var row := ListRow.make(tr(String(t.title)), tr(String(t.summary)),
			CreatorLibrary.icon_of(t))
		row.name = "Piece_" + kind
		var k := kind
		row.pressed.connect(func() -> void:
			picked.emit(k)
			close())
		list.add_child(row)
