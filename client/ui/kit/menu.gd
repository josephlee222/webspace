class_name Menu
extends Overlay
## A list of actions for one thing (UI kit 2, K1): a popover next to the
## button or card it belongs to on desktop, an action sheet along the
## bottom on phones. Replaces Godot's PopupMenu, which is small on phones
## and ignores the kit theme.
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

var list: MenuList
var title_label: Label
## Pads the plain title in line with the items' icons.
var _title_pad: MarginContainer
## Picture, title and subtitle over the items on phones (set_header).
var header: MarginContainer
var header_picture: Thumbnail
var header_title: Label
var header_subtitle: Label
var _column: VBoxContainer


static func make(items: Array = [], title := "") -> Menu:
	var m := Menu.new()
	m.list.add(items)
	m.title = title
	return m


func _init() -> void:
	super()
	name = "Menu"
	layer = 4  # UiStack.Layer.MENU
	desktop_style = &"MenuPanel"
	desktop_width = 240.0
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
	header = B.named(B.pad(&"Pad8", B.hbox(&"", [header_picture, lines])), "Header")
	header.visible = false
	_column.add_child(header)
	list = MenuList.new()
	list.picked.connect(pick)
	_column.add_child(list)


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
	header_title.text = title_text
	header_subtitle.text = subtitle
	header_subtitle.visible = subtitle != ""
	header_picture.texture = picture
	header_picture.tint = tint
	header_picture.fallback_icon = &"box"
	header_picture.fallback_icon_dp = 20.0
	_prepare()


func _has_header() -> bool:
	return header_title.text != ""


func _prepare() -> void:
	header.visible = _has_header() and compact
	title_label.visible = title_label.text != "" and compact and not _has_header()
	_title_pad.visible = title_label.visible
	if title_label.visible:
		title_label.custom_minimum_size.y = Ui.dp(32)
		title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER


## Menus opened by a tap or click get no focus ring; from keys or a
## gamepad the first item takes focus (Overlay._focus_first).


## The items arrive one after another as the menu opens.
func _presented() -> void:
	Motion.stagger(list.get_children(), Motion.Kind.NUDGE)


func pick(id: StringName) -> void:
	if not is_open():
		return
	close()
	picked.emit(id)
