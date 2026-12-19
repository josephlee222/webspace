class_name IdentityCard
extends VBoxContainer
## Settings > Identity (v0.3 M15.5): a card for your identity (your tag,
## or that each server sees its own, and when it was made; whether it is
## backed up) with Back up and Restore; then, below the Privacy toggle (a
## plain settings row), the servers that know you, each with Forget, and
## the people you blocked (M15.12), each with Unblock. Data from
## SettingsModel.identity() and blocked().
##
## Laid out from the device session 2 mockups: the card is padded, its
## backup status is a flat banner (amber until backed up, then green), and
## the lists sit in cards of their own. The lists are a separate node,
## `lists`, that the settings page places after the Privacy toggle.

const DISC_DP := 44.0
const DISC_ICON_DP := 20.0

var title_label: Label
var tag_label: Label
var made_label: Label
var warning: Banner
## The saved identity was sealed on another device or OS account (M15-B).
var locked: Banner
var backed: Banner
var backup_button: Button
var restore_button: Button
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
	theme_type_variation = &"Loose"
	var disc := IconDisc.of(&"key-round", &"accent", DISC_DP, DISC_ICON_DP)
	title_label = Text.heading("Your identity")
	tag_label = B.data(Text.caption("")) as Label
	made_label = B.data(Text.caption("")) as Label
	warning = B.named(Banner.make(Banner.Kind.WARNING,
		"Not backed up. If you lose this device, you lose this identity and what spaces saved for you."), "NotBackedUp")
	locked = B.named(Banner.make(Banner.Kind.ERROR,
		"This device couldn't open your saved identity, so it made a new one. Restore your old one from its recovery phrase or backup file."), "LockedOut")
	backed = B.named(Banner.make(Banner.Kind.SUCCESS, ""), "BackedUp")
	for b: Banner in [warning, locked, backed]:
		b.flat = true
	backup_button = B.named(B.expand(B.button("Back up", &"AccentButton", model.open_backup)), "BackUp")
	restore_button = B.named(B.expand(B.button("Restore", &"OutlineButton", model.open_restore)), "Restore")
	var head := B.hbox(&"", [disc, B.expand(B.vbox(&"Flush", [title_label, tag_label, made_label]))])
	add_child(B.card(B.pad(&"Pad16", B.vbox(&"", [head, locked, warning, backed,
		B.hbox(&"", [backup_button, restore_button])]))))
	servers = B.named(B.vbox(&"Flush"), "Servers") as VBoxContainer
	servers_box = B.section("Servers that know you", [B.card(servers),
		Text.wrapped("Forget makes you a new person on that server. What it saved for you stays there.", &"MutedLabel")])
	blocked = B.named(B.vbox(&"Flush"), "Blocked") as VBoxContainer
	blocked_box = B.section("People you blocked", [B.card(blocked)])
	lists = B.named(B.vbox(&"Roomy", [servers_box, blocked_box]), "IdentityLists") as VBoxContainer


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
	warning.visible = how == "" and not locked.visible
	backed.visible = how != ""
	backed.text = tr("Backed up with a recovery phrase") if how == "phrase" else tr("Backed up to a file")
	backup_button.text = tr("Back up") if how == "" else tr("Back up again")
	backup_button.theme_type_variation = &"AccentButton" if how == "" else &"OutlineButton"
	var list: Array = info.servers
	servers_box.visible = not list.is_empty()
	for c in servers.get_children():
		c.queue_free()
	for s: Dictionary in list:
		var row := ListRow.make(s.host, tr("You are %s here") % s.tag)
		B.data(row.title_label)
		B.data(row.subtitle_label)
		row.set_leading(PersonChip.initial(s.host, s.origin))
		row.clickable = false
		row.add_trailing(B.button("Forget", &"OutlineDangerButton", confirm_forget.bind(s.origin, s.host),
			tr("Forget %s") % s.host))
		servers.add_child(row)
	_render_blocked()


func _render_blocked() -> void:
	var people := _model.blocked()
	blocked_box.visible = not people.is_empty()  # an empty box would still add a gap
	for c in blocked.get_children():
		c.queue_free()
	for p: Dictionary in people:
		var row := ListRow.make(p.name if p.name != "" else p.tag, p.host)
		B.data(row.title_label)
		B.data(row.subtitle_label)
		row.set_leading(PersonChip.initial(p.name, p.key))
		row.clickable = false
		row.add_trailing(B.button("Unblock", &"OutlineButton", _model.unblock.bind(p.origin, p.key),
			tr("Unblock %s") % p.name))
		blocked.add_child(row)


## Asks before forgetting a server's identity: there is no undo.
func confirm_forget(origin: String, host: String) -> Dialog:
	dialog = Dialog.confirm(tr("Forget your identity on %s?") % host,
		"The server will see a new person next time. What it saved for you stays there, but you can't get it back.",
		"Forget", Dialog.Style.DANGER)
	dialog.chosen.connect(func(id: StringName, _t: String) -> void:
		if id == &"ok":
			_model.forget(origin))
	dialog.open()
	return dialog
