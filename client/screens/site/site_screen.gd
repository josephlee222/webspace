class_name SiteScreen
extends Screen
## The site panel: one place for what the address's lock knows. A Popover under
## the lock on larger screens, an action sheet on phones: the connection (with
## what it means), the server and the room in one small card, and the address
## with a Copy button. Back, Esc or a click outside closes it. A space from a
## server has "Spaces on this server" in the card, and any space "About this
## space" under its address.
##
## Kept low so the world stays in view (device session 2, the user's pick
## of the mockups): on a wide sheet (a phone held sideways) the card and
## the address (with "About this space") sit side by side, in a Split; on a narrow one they stack.
##
## Router.open(&"site", {anchor, url, file, failed, in_room, people}).

## Below this width (dp) the card and the address stack: a phone's
## sideways sheet (UiTokens' 640 dp at most, less its padding) fits both.
const SPLIT_MIN_DP := 520.0
## The desktop popover's width: room for "Connection is not secure".
const POPOVER_DP := 420.0

## The open panel (tests).
var popover: Popover
var header: SheetHeader
var detail: Label
var server_row: ListRow
var room_row: ListRow
var spaces_row: ListRow
var info_row: ListRow
var address_field: TextField
## The server and room card, and the card beside the address when wide.
var facts: PanelContainer
var split: Split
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
	detail = B.named(Text.wrapped(m.detail(), &"small"), "Detail")
	server_row = _fact(m.server(), &"hard-drive", "Server", "Server")
	room_row = _fact(m.room(), &"users", "Room", "Room")
	spaces_row = B.named(ListRow.make(tr("Spaces on this server"), "", &"layout-grid"), "Spaces") as ListRow
	spaces_row.add_chevron()
	spaces_row.visible = m.has_spaces()
	spaces_row.pressed.connect(func() -> void:
		popover.close()
		m.open_spaces())
	info_row = B.named(ListRow.make(tr("About this space"), "", &"info"), "Info") as ListRow
	info_row.add_chevron()
	info_row.pressed.connect(func() -> void:
		popover.close()
		m.open_info())
	facts = B.named(B.card(B.vbox(&"none", [server_row, room_row, spaces_row])), "Facts")
	facts.visible = server_row.visible or room_row.visible
	address_field = B.named(TextField.new(), "Address")
	address_field.text = m.address()
	address_field.read_only = true
	address_field.edit.accessibility_name = "Address"
	address_field.set_action(&"copy", tr("Copy address"), _copy)
	B.data(address_field.edit)
	var about := B.card(info_row)
	about.visible = m.has_info()
	split = B.split(facts, B.vbox(&"md", [B.section("Address", [address_field]), about]))
	split.min_dp = SPLIT_MIN_DP
	var body := B.vbox(&"", [B.hbox(&"", [disc, B.expand(header)]), detail, split])
	popover = Popover.make(body, POPOVER_DP)
	popover.closed.connect(_on_popover_closed.bind(popover))
	if is_instance_valid(_anchor) and _anchor.is_visible_in_tree():
		popover.open_at(_anchor, self)
	else:
		popover.open(self)


## One line of the card: what it says, with its kind ("Server") at the end.
func _fact(text: String, icon_name: StringName, kind: String, node_name: String) -> ListRow:
	var row := B.named(B.data(ListRow.make(text, "", icon_name)), node_name) as ListRow
	row.clickable = false
	row.add_trailing(Text.caption(kind))
	row.visible = text != ""
	return row


## Puts the address on the clipboard and says so.
func _copy() -> void:
	DisplayServer.clipboard_set((model as SiteModel).address())
	Notice.say(tr("Address copied"), &"good")


func conceal() -> void:
	if popover and popover.is_open() and not _from_popover:
		popover.close()


func _on_popover_closed(which: Popover) -> void:
	if which != popover or _from_popover:
		return
	_from_popover = true
	close()
