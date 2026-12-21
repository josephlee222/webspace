class_name Menu
extends Overlay
## A list of actions for one thing (UI kit 2, K1): a popover next to the
## button or card it belongs to on desktop, an action sheet along the
## bottom on phones. Replaces Godot's PopupMenu, which is small on phones
## and ignores the kit theme. On a phone held sideways the action sheet
## runs down the right edge instead, its items in two columns and the last
## group (such as Leave) along the bottom (v0.3.1 X6), or one column when
## the labels are too long for two side by side. The items scroll when
## they don't fit the screen's height; the bottom group stays.
##
##     var m := Menu.make([
##         {id = &"open", text = "Open", icon = &"external-link"},
##         {id = &"remove", text = "Remove", icon = &"trash-2", destructive = true},
##     ], "Plaza")
##     m.picked.connect(func(id: StringName) -> void: ...)
##     m.open_at(card)

signal picked(id: StringName)

## The header picture's size in dp (set_header).
const HEADER_PICTURE_DP := 40.0
## The side form lays out this many items or more in two columns.
const TWO_COLUMNS_FROM := 5

## The items (the left column in the two-column form: use item() to find
## one in any column).
var list: MenuList
## The two-column form's right column and its bottom group (empty in the
## other forms).
var list_right: MenuList
var footer_list: MenuList
var title_label: Label
## Pads the plain title in line with the items' icons.
var _title_pad: MarginContainer
## Picture, title and subtitle over the items on phones (set_header).
var header: MarginContainer
var header_picture: Thumbnail
var header_title: Label
var header_subtitle: Label
## Closes the menu: in the header of the two-column form, which has no
## page beside it to tap.
var header_close: IconButton
var _column: VBoxContainer
var _columns: HBoxContainer
var _footer_rule: HSeparator
var _items: Array = []
var _two_columns := false
var _rich_header := false


static func make(items: Array = [], title := "") -> Menu:
	var m := Menu.new()
	m.set_items(items)
	m.title = title
	return m


func _init() -> void:
	super()
	name = "Menu"
	layer = 4  # UiStack.Layer.MENU
	desktop_style = &"MenuPanel"
	desktop_width = 240.0
	side_when_sideways = true
	_column = VBoxContainer.new()
	_column.theme_type_variation = &"TightVBox"
	edge_inset.add_child(_column)
	title_label = Text.line("", &"CaptionLabel")
	title_label.visible = false
	title_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # the thing's name: data
	_title_pad = B.named(B.pad(&"Pad8", title_label), "Title")
	_title_pad.visible = false
	_column.add_child(_title_pad)
	header_picture = B.named(Thumbnail.make(Color(0, 0, 0, 0), UiTokens.RADIUS_SM), "Picture")
	header_picture.custom_minimum_size = Vector2.ONE * Ui.dp(HEADER_PICTURE_DP)
	header_title = B.named(B.data(Text.line("", &"HeadingLabel")), "Title")
	header_subtitle = B.named(B.data(Text.line("", &"CaptionLabel")), "Subtitle")
	var lines := B.expand(B.vbox(&"Flush", [header_title, header_subtitle]))
	lines.alignment = BoxContainer.ALIGNMENT_CENTER  # level with the picture
	header_close = IconButton.make(&"x", "Close", close)
	header_close.visible = false
	header = B.named(B.pad(&"Pad8", B.hbox(&"", [header_picture, lines, header_close])), "Header")
	header.visible = false
	_column.add_child(header)
	list = _new_list()
	list_right = _new_list()
	_columns = B.named(B.hbox(&"", [B.expand(list), B.expand(list_right)]), "Columns")
	fit_scroll = B.named(B.scroll(_columns), "Items") as ScrollContainer
	_column.add_child(fit_scroll)
	_footer_rule = HSeparator.new()
	_footer_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(_footer_rule)
	footer_list = _new_list()
	_column.add_child(footer_list)
	_arrange(false)


func _new_list() -> MenuList:
	var l := MenuList.new()
	l.picked.connect(pick)
	return l


## The items, as for MenuList.add (dictionaries; {separator = true} between
## groups). Replaces any shown.
func set_items(items: Array) -> void:
	_items = items.duplicate()
	_arrange(_two_columns)


func _item_count() -> int:
	return _items.filter(func(it: Dictionary) -> bool: return not it.get("separator", false)).size()


## The item for `id` in any column, or null.
func item(id: StringName) -> Button:
	for l: MenuList in [list, list_right, footer_list]:
		if l.item(id):
			return l.item(id)
	return null


## Fills the lists: one column, or (two_columns) the groups before the last
## separator across two columns, row by row, and the last group below.
func _arrange(two_columns: bool) -> void:
	_two_columns = two_columns
	for l: MenuList in [list, list_right, footer_list]:
		l.clear()
	var footer: Array = []
	var body := _items
	var cut := -1
	for i in _items.size():
		if _items[i].get("separator", false):
			cut = i
	if two_columns and cut > 0:
		body = _items.slice(0, cut)
		footer = _items.slice(cut + 1)
	if not two_columns:
		list.add(body)
	else:
		var n := 0
		for it: Dictionary in body:
			if it.get("separator", false):
				continue  # the columns read as one group
			(list if n % 2 == 0 else list_right).add([it])
			n += 1
	footer_list.add(footer)
	list_right.visible = two_columns
	_footer_rule.visible = not footer.is_empty()
	footer_list.visible = not footer.is_empty()


## Shown above the items on phones (the thing the menu is about, such as a
## space's title: shown as is, never translated).
var title: String:
	get:
		return title_label.text
	set(value):
		title_label.text = value
		_prepare()


## A richer heading for phones (v0.2 M7-A): the space's picture (or its
## tint while there is none), its title and a subtitle such as the host.
## Title and subtitle are data. Replaces `title` while set.
func set_header(title_text: String, subtitle := "", picture: Texture2D = null, tint := Color(0, 0, 0, 0)) -> void:
	_rich_header = title_text != ""
	header_title.text = title_text
	header_subtitle.text = subtitle
	header_subtitle.visible = subtitle != ""
	header_picture.texture = picture
	header_picture.tint = tint
	header_picture.fallback_icon = &"box"
	header_picture.fallback_icon_dp = 20.0
	_prepare()


func _has_header() -> bool:
	return _rich_header


func _prepare() -> void:
	var columns := side and _item_count() >= TWO_COLUMNS_FROM
	if columns != _two_columns:
		_arrange(columns)
	if columns and _columns.get_combined_minimum_size().x > side_max_width() - Ui.dp(UiTokens.SPACE_LG) * 2.0:
		_arrange(false)  # labels too long to sit side by side: one column, which scrolls
	# The side form always has a header: it carries the close button, and
	# the plain title moves into it.
	header_close.visible = side
	header.visible = compact and (_has_header() or side)
	header_picture.visible = _has_header()
	if side and not _has_header():
		header_title.text = title_label.text
		header_subtitle.visible = false
	title_label.visible = title_label.text != "" and compact and not _has_header() and not side
	_title_pad.visible = title_label.visible
	if title_label.visible:
		title_label.custom_minimum_size.y = Ui.dp(32)
		title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER


## Menus opened by a tap or click get no focus ring; from keys or a
## gamepad the first item takes focus (Overlay._focus_first).


## The items arrive one after another as the menu opens.
func _presented() -> void:
	var items: Array[Node] = []
	for l: MenuList in [list, list_right, footer_list]:
		items.append_array(l.get_children())
	Motion.stagger(items, Motion.Kind.NUDGE)


func pick(id: StringName) -> void:
	if not is_open():
		return
	close()
	picked.emit(id)
