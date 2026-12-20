class_name MenuScreen
extends Screen
## The app menu (plan M6.13; v0.2 M7.12, M7.14): the kit Menu, so a
## dropdown by the ⋯ button on desktop with each command's keycaps, and an
## action sheet on phones headed by the open space (picture, title, host).
## Esc or gamepad Start opens it too (after Esc has freed a captured mouse).
## A pick, Back, Esc or a click outside closes it.
##
## Router.open(&"menu", {in_space, anchor, touch, title, host, picture,
## tint, bookmarked, page, tabs}): `anchor` is the Control it drops from
## (the ⋯ button); without one it hangs from the top-right corner. `page`
## &"tabs" with `tabs` [{title, current}] lists the open tabs (MenuModel).

## The open menu (tests).
var menu: Menu
var _anchor: Control
var _from_menu := false  # the menu closed itself (a pick, Esc, outside)


func make_model() -> ScreenModel:
	return MenuModel.new()


func build() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func enter(args: Dictionary) -> void:
	var m := model as MenuModel
	m.in_space = args.get("in_space", AppState.in_space)
	m.touch = args.get("touch", AppState.compact)
	m.has_keys = args.get("has_keys", not Platform.is_mobile() or InputMode.keys_or_pad_seen)
	m.space_title = args.get("title", "")
	m.space_host = args.get("host", "")
	m.space_picture = args.get("picture")
	m.space_tint = args.get("tint", MenuModel.NO_TINT)
	m.bookmarked = args.get("bookmarked", false)
	m.page = args.get("page", &"")
	m.tab_list = args.get("tabs", [])
	_anchor = args.get("anchor")


func present() -> void:
	show()
	_from_menu = false
	var m := model as MenuModel
	menu = Menu.make(m.items())
	menu.name = "AppMenu"
	if m.page == &"tabs":
		menu.title = tr("Tabs")
	elif m.touch and m.in_space and m.space_title != "":
		menu.set_header(m.space_title, m.space_host, m.space_picture, m.space_tint)
	menu.picked.connect(pick)
	menu.closed.connect(_on_menu_closed.bind(menu))
	if is_instance_valid(_anchor) and _anchor.is_visible_in_tree():
		menu.open_at(_anchor, self)
	else:
		# No button to hang from: the top-right corner, where ⋯ usually is.
		menu.place = Overlay.Place.ANCHOR
		var r := get_global_rect()
		menu.anchor_rect = Rect2(Vector2(r.end.x - Ui.dp(UiTokens.MIN_TOUCH), r.position.y), Vector2.ONE * Ui.dp(UiTokens.MIN_TOUCH))
		menu.open(self)


func conceal() -> void:
	if menu and menu.is_open() and not _from_menu:
		menu.close()  # it slides out and frees itself; this empty layer stays


## The item for `id` (tests), or null when not listed.
func button(id: StringName) -> Button:
	return menu.item(id) if menu else null


func pick(id: StringName) -> void:
	_from_menu = true
	close()
	model.pick(id)


func _on_menu_closed(which: Menu) -> void:
	if which != menu or _from_menu:
		return
	_from_menu = true
	close()
