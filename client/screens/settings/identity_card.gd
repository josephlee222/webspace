class_name IdentityCard
extends VBoxContainer
## Settings > Identity (v0.3 M15.5): your tag and when the identity was
## made, whether it is backed up, Back up and Restore, then the servers
## that know you, each with Forget, and the people you blocked (M15.12),
## each with Unblock. Data from SettingsModel.identity() and blocked().

var tag_label: Label
var made_label: Label
var warning: Banner
## The saved identity was sealed on another device or OS account (M15-B).
var locked: Banner
var backed_label: Label
var backup_button: Button
var restore_button: Button
var servers_title: Label
var servers: VBoxContainer
var blocked_title: Label
var blocked: VBoxContainer
## The last confirm opened (tests).
var dialog: Dialog

var _model: SettingsModel


func _init(model: SettingsModel) -> void:
	_model = model
	name = "IdentityCard"
	theme_type_variation = &"Loose"
	tag_label = B.data(Text.heading("")) as Label
	made_label = B.data(Text.caption("")) as Label
	warning = B.named(Banner.make(Banner.Kind.WARNING,
		"Not backed up. If you lose this device, you lose this identity and what spaces saved for you."), "NotBackedUp")
	locked = B.named(Banner.make(Banner.Kind.ERROR,
		"This device couldn't open your saved identity, so it made a new one. Restore your old one from its recovery phrase or backup file."), "LockedOut")
	backed_label = B.named(Text.caption(""), "BackedUp") as Label
	backup_button = B.named(B.button("Back up", &"AccentButton", model.open_backup), "BackUp")
	restore_button = B.named(B.button("Restore", &"Button", model.open_restore), "Restore")
	var card := B.card(B.vbox(&"", [B.vbox(&"Snug", [tag_label, made_label]), locked, warning, backed_label,
		B.flow(&"Snug", [backup_button, restore_button])]))
	add_child(card)
	servers_title = Text.caption("Servers that know you")
	servers = B.named(B.vbox(&"Flush"), "Servers") as VBoxContainer
	add_child(servers_title)
	add_child(servers)
	blocked_title = Text.caption("People you blocked")
	blocked = B.named(B.vbox(&"Flush"), "Blocked") as VBoxContainer
	add_child(blocked_title)
	add_child(blocked)


func render() -> void:
	var info := _model.identity()
	if info.is_empty():
		visible = false
		return
	tag_label.text = info.tag if info.tag != "" else tr("A different tag on each server")
	made_label.text = tr("Made %s") % info.made if info.made != "" else ""
	var how: String = info.backed_up
	locked.visible = info.get("locked_out", false)
	warning.visible = how == "" and not locked.visible
	backed_label.visible = how != ""
	backed_label.text = tr("Backed up with a recovery phrase") if how == "phrase" else tr("Backed up to a file")
	backup_button.text = tr("Back up") if how == "" else tr("Back up again")
	var list: Array = info.servers
	servers_title.visible = not list.is_empty()
	for c in servers.get_children():
		c.queue_free()
	for s: Dictionary in list:
		var row := ListRow.make(s.host, s.tag)
		B.data(row.title_label)
		B.data(row.subtitle_label)
		row.clickable = false
		row.add_trailing(B.button("Forget", &"FlatDangerButton", confirm_forget.bind(s.origin, s.host),
			tr("Forget %s") % s.host))
		servers.add_child(row)
	_render_blocked()


func _render_blocked() -> void:
	var people := _model.blocked()
	blocked_title.visible = not people.is_empty()
	blocked.visible = blocked_title.visible  # an empty box would still add a gap
	for c in blocked.get_children():
		c.queue_free()
	for p: Dictionary in people:
		var row := ListRow.make(p.name if p.name != "" else p.tag, p.host)
		B.data(row.title_label)
		B.data(row.subtitle_label)
		row.set_leading(PersonChip.initial(p.name, p.key))
		row.clickable = false
		row.add_trailing(B.button("Unblock", &"FlatButton", _model.unblock.bind(p.origin, p.key),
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
