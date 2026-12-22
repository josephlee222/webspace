class_name IdentityCard
extends VBoxContainer
## Settings > Identity: a card for your identity (your tag, or that each server
## sees its own, and when it was made; whether it is backed up) with Back up
## and Restore; then, below the Privacy toggle (a plain settings row), the
## servers that know you, each with Forget, and the people you blocked, each
## with Unblock. Data from SettingsModel.identity() and blocked().
##
## Laid out from the device session 2 mockups: the card is padded, its
## backup status is a flat banner (amber until backed up, then green), and
## the lists sit in cards of their own. The lists are a separate node,
## `lists`, that the settings page places after the Privacy toggle.
##
## In a browser the card is about the one server whose page it is: who the
## browser remembers, becoming the person from the app, and leaving.

const DISC_DP := 44.0
const DISC_ICON_DP := 20.0

var title_label: Label
var tag_label: Label
var made_label: Label
var warning: Banner
## The saved identity was sealed on another device or OS account.
var locked: Banner
## A browser that keeps nothing for this page.
var not_kept: Banner
var backed: Banner
var backup_button: Button
var restore_button: Button
var app_button: Button
var leave_button: Button
## The servers and blocked people, placed by the settings page.
var lists: VBoxContainer
var servers_box: VBoxContainer
var servers: VBoxContainer
var blocked_box: VBoxContainer
var blocked: VBoxContainer
## The last confirm opened (tests).
var dialog: Dialog

var _model: SettingsModel


func _init(model: SettingsModel) -> void:
	_model = model
	name = "IdentityCard"
	B.spacing(self, &"lg")
	var disc := IconDisc.of(&"key-round", &"accent", DISC_DP, DISC_ICON_DP)
	title_label = Text.wrapped("Your identity", &"heading")
	tag_label = B.data(Text.wrapped("", &"caption")) as Label
	made_label = B.data(Text.wrapped("", &"caption")) as Label
	warning = B.named(Banner.make(&"warn",
		"Not backed up. If you lose this device, you lose this identity and what spaces saved for you."), "NotBackedUp")
	locked = B.named(Banner.make(&"danger",
		"This device couldn't open your saved identity, so it made a new one. Restore your old one from its recovery phrase or backup file."), "LockedOut")
	not_kept = B.named(Banner.make(&"danger", AppWebStorage.warning()), "NotKept")
	backed = B.named(Banner.make(&"good", ""), "BackedUp")
	for b: Banner in [warning, locked, not_kept, backed]:
		b.flat = true
	backup_button = B.named(B.expand(B.button("Back up", &"filled", model.open_backup, &"accent")), "BackUp")
	restore_button = B.named(B.expand(B.button("Restore", &"outline", model.open_restore)), "Restore")
	app_button = B.named(B.expand(B.button("Use your app's identity", &"tonal", model.open_app_code, &"accent")), "UseApp")
	leave_button = B.named(B.expand(B.button("Leave", &"outline", confirm_leave, &"danger")), "Leave")
	app_button.visible = false  # only in a browser (_render_page)
	leave_button.visible = false
	var head := B.hbox(&"", [disc, B.expand(B.vbox(&"none", [title_label, tag_label, made_label]))])
	add_child(B.card(B.pad(&"lg", B.vbox(&"", [head, not_kept, locked, warning, backed,
		B.wrap_row(&"sm", [backup_button, restore_button, app_button, leave_button])]))))
	servers = B.named(B.vbox(&"none"), "Servers") as VBoxContainer
	servers_box = B.section("Servers that know you", [B.card(servers),
		Text.wrapped("Forget makes you a new person on that server. What it saved for you stays there.", &"small")])
	blocked = B.named(B.vbox(&"none"), "Blocked") as VBoxContainer
	blocked_box = B.section("People you blocked", [B.card(blocked)])
	lists = B.named(B.vbox(&"2xl", [servers_box, blocked_box]), "IdentityLists") as VBoxContainer


func render() -> void:
	var info := _model.identity()
	visible = not info.is_empty()
	lists.visible = visible
	if info.is_empty():
		return
	tag_label.text = tr("%s on every server") % info.tag if info.tag != "" else tr("A different tag on each server")
	made_label.text = tr("Made %s") % info.made if info.made != "" else ""
	made_label.visible = made_label.text != ""
	var how: String = info.backed_up
	locked.visible = info.get("locked_out", false)
	not_kept.visible = info.get("not_kept", false)
	warning.visible = how == "" and not locked.visible and not not_kept.visible
	backed.visible = how != ""
	backed.text = tr("Backed up with a recovery phrase") if how == "phrase" else tr("Backed up to a file")
	backup_button.text = tr("Back up") if how == "" else tr("Back up again")
	B.look_of(backup_button, &"filled" if how == "" else &"outline", &"accent" if how == "" else &"neutral")
	var list: Array = info.servers
	servers_box.visible = not list.is_empty()
	for c in servers.get_children():
		c.queue_free()
	for s: Dictionary in list:
		var row := ListRow.make(s.host, tr("You are %s here") % s.tag)
		B.data(row.title_label)
		B.data(row.subtitle_label)
		row.set_leading(Avatar.of(s.host, s.origin))
		row.clickable = false
		row.add_trailing(B.button("Forget", &"outline", confirm_forget.bind(s.origin, s.host), &"danger",
			tr("Forget %s") % s.host))
		servers.add_child(row)
	_render_blocked()
	if info.get("page", "") != "":
		_render_page(info)


## The card in a browser. Nothing to back up there: a person who wants to keep
## who they are uses the app.
func _render_page(info: Dictionary) -> void:
	servers_box.visible = false
	warning.visible = false
	locked.visible = false
	backup_button.visible = false
	restore_button.visible = false
	leave_button.visible = true
	tag_label.text = tr("You are %s here") % info.page_tag
	made_label.text = (tr("The same person on %s as in your app") if info.adopted
		else tr("This browser remembers you on %s")) % info.page
	made_label.visible = not not_kept.visible or info.adopted
	app_button.visible = not info.adopted


func _render_blocked() -> void:
	var people := _model.blocked()
	blocked_box.visible = not people.is_empty()  # an empty box would still add a gap
	for c in blocked.get_children():
		c.queue_free()
	for p: Dictionary in people:
		var row := ListRow.make(p.name if p.name != "" else p.tag, p.host)
		B.data(row.title_label)
		B.data(row.subtitle_label)
		row.set_leading(Avatar.of(p.name, p.key))
		row.clickable = false
		row.add_trailing(B.button("Unblock", &"outline", _model.unblock.bind(p.origin, p.key), &"neutral",
			tr("Unblock %s") % p.name))
		blocked.add_child(row)


## Asks before forgetting a server's identity: there is no undo.
func confirm_forget(origin: String, host: String) -> Dialog:
	dialog = Dialog.confirm(tr("Forget your identity on %s?") % host,
		"The server will see a new person next time. What it saved for you stays there, but you can't get it back.",
		"Forget", &"danger")
	dialog.chosen.connect(func(id: StringName, _t: String) -> void:
		if id == &"ok":
			_model.forget(origin))
	dialog.open()
	return dialog


## Asks before this browser forgets the person.
func confirm_leave() -> Dialog:
	var info := _model.identity()
	dialog = Dialog.confirm(tr("Leave %s in this browser?") % info.page,
		"This browser forgets who you are here. You stay the same person in your app." if info.adopted
		else "This browser forgets who you are here, and you can't get back what the server saved for you.",
		"Leave", &"danger")
	dialog.chosen.connect(func(id: StringName, _t: String) -> void:
		if id == &"ok":
			_model.left.emit())
	dialog.open()
	return dialog
