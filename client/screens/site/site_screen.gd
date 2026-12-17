class_name SiteScreen
extends Screen
## The site panel (v0.2 M7.15, review D4): one place for what the
## address's lock knows. A Popover under the lock on larger screens, an
## action sheet on phones: the connection (with what it means), the
## server, the room and who is in it, and the address to select and copy.
## Back, Esc or a click outside closes it.
##
## Router.open(&"site", {anchor, url, file, failed, in_room, people}).

## The open panel (tests).
var popover: Popover
var header: SheetHeader
var detail: Label
var server_row: ListRow
var room_row: ListRow
var address_field: TextField
var _anchor: Control
var _from_popover := false


func make_model() -> ScreenModel:
	return SiteModel.new()


func build() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func enter(args: Dictionary) -> void:
	_anchor = args.get("anchor")
	(model as SiteModel).set_from(args)


func present() -> void:
	show()
	_from_popover = false
	var m := model as SiteModel
	header = SheetHeader.make(m.title(), "", false, true)
	header.closed.connect(close)
	var disc := IconDisc.of(m.icon(), m.tone(), UiTokens.MIN_TOUCH, UiTokens.SPACE_XL)
	detail = B.named(Text.wrapped(m.detail(), &"MutedLabel"), "Detail")
	server_row = B.named(B.data(ListRow.make(m.server(), "", &"hard-drive")), "Server")
	server_row.clickable = false
	server_row.visible = m.server() != ""
	room_row = B.named(B.data(ListRow.make(m.room(), "", &"users")), "Room")
	room_row.clickable = false
	room_row.visible = m.room() != ""
	address_field = B.named(TextField.new(), "Address")
	address_field.text = m.address()
	address_field.read_only = true
	address_field.edit.accessibility_name = "Address"
	B.data(address_field.edit)
	var body := B.vbox(&"", [B.hbox(&"", [disc, B.expand(header)]), detail, server_row, room_row,
		B.section("Address", [address_field])])
	popover = Popover.make(body)
	popover.closed.connect(_on_popover_closed.bind(popover))
	if is_instance_valid(_anchor) and _anchor.is_visible_in_tree():
		popover.open_at(_anchor, self)
	else:
		popover.open(self)


func conceal() -> void:
	if popover and popover.is_open() and not _from_popover:
		popover.close()


func _on_popover_closed(which: Popover) -> void:
	if which != popover or _from_popover:
		return
	_from_popover = true
	close()
