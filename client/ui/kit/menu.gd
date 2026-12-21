class_name Menu
extends Overlay
## A list of actions for one thing (UI kit 2, K1): a popover next to the
## button or card it belongs to on desktop, an action sheet along the
## bottom on phones. Replaces Godot's PopupMenu, which is small on phones
## and ignores the kit theme. On a phone held sideways the action sheet
## runs down the right edge instead, its items in one column that scrolls
## and the last group (such as Leave) pinned along the bottom (v0.3.1 X6;
## one column since 0.4.0 device session 2). In every form the items
## scroll when they don't fit the screen's height.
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

## The items (all but the bottom group in the side form: use item() to
## find one anywhere).
var list: MenuList
## The side form's bottom group (empty in the other forms).
var footer_list: MenuList
var title_label: Label
## Pads the plain title in line with the items' icons.
var _title_pad: MarginContainer
## Picture, title and subtitle over the items on phones (set_header).
var header: MarginContainer
var header_picture: Thumbnail
var header_title: Label
var header_subtitle: Label
## Closes the menu: in the header of the side form, which has little page
## beside it to tap.
var header_close: IconButton
var _column: VBoxContainer
var _footer_rule: HSeparator
var _items: Array = []
var _split := false  # the last group pinned along the bottom (side form)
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
	fit_scroll = B.named(B.scroll(list), "Items") as ScrollContainer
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
	_arrange(_split)


## The item for `id` in any column, or null.
func item(id: StringName) -> Button:
	for l: MenuList in [list, footer_list]:
		if l.item(id):
			return l.item(id)
	return null


## Fills the lists: every item in one, or (split) the groups before the
## last separator in the scrolling list and the last group pinned below.
func _arrange(split: bool) -> void:
	_split = split
	for l: MenuList in [list, footer_list]:
		l.clear()
	var footer: Array = []
	var body := _items
	var cut := -1
	for i in _items.size():
		if _items[i].get("separator", false):
			cut = i
	if split and cut > 0:
		body = _items.slice(0, cut)
		footer = _items.slice(cut + 1)
	list.add(body)
	footer_list.add(footer)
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
	if side != _split:
		_arrange(side)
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
	for l: MenuList in [list, footer_list]:
		items.append_array(l.get_children())
	Motion.stagger(items, Motion.Kind.NUDGE)


func pick(id: StringName) -> void:
	if not is_open():
		return
	close()
	picked.emit(id)
