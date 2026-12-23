class_name CreatorPublishDialogs
extends RefCounted
## Test on server and Publish in the editor: the Publish sheet, the Add a
## server dialog (an invite link, or the address of a server that made this
## person a creator already) and the conflict dialog when someone else
## published since this project last did: replace theirs, or open theirs as a
## copy, and Delete from the server's. CreatorScreen adds the sheet to itself.

var model: CreatorModel
var sheet: CreatorPublishSheet
## Opens the editor's Checks sheet (Show checks).
var open_checks := Callable()
## Called whenever the publisher changes (the top bar's busy state).
var on_change := Callable()
var _watched: CreatorPublisher


func _init(m: CreatorModel, checks: Callable) -> void:
	model = m
	open_checks = checks
	sheet = CreatorPublishSheet.new(m)
	sheet.show_checks.connect(func() -> void: open_checks.call())
	sheet.add_server_pressed.connect(add_server)
	sheet.conflict_found.connect(_conflict)
	sheet.delete_pressed.connect(_delete)


func sheets() -> Array[Sheet]:
	return [sheet]


## Wires the top bar's Test and Publish; `compact` answers the screen's
## layout at the time.
func connect_bar(bar: CreatorTopBar, compact: Callable) -> void:
	on_change = func() -> void: bar.show_state(model)
	bar.test_pressed.connect(func() -> void: open(compact.call(), true))
	bar.publish_pressed.connect(func() -> void: open(compact.call()))


## Opens the Publish sheet (`test`: and runs Test on server once the space
## has its address, with `stand_ins` players for Try a round): from the bottom
## on an upright phone, else on the right.
func open(compact: bool, test := false, stand_ins := 0) -> void:
	if model.publisher == null:
		return
	watch()
	var area := sheet.get_viewport_rect().size if sheet.is_inside_tree() else Vector2.ONE
	sheet.edge = Sheet.Edge.BOTTOM if compact and area.y > area.x else Sheet.Edge.RIGHT
	sheet.open_for(test, stand_ins)


## Follows the model's publisher (it arrives after the screen is built).
func watch() -> void:
	var p := model.publisher
	if p == _watched or p == null:
		return
	_watched = p
	p.changed.connect(func() -> void:
		if sheet.is_open():
			sheet.show_state()
		if on_change.is_valid():
			on_change.call())


func add_server() -> void:
	var p := model.publisher
	var d := Dialog.make(tr("Add a server"),
		tr("Paste the invite link its host sent you, or the server's address if you make spaces there already."))
	d.add_field("", "", tr("webspace://example.org/_invite/…"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"add", tr("Add"), &"accent")
	d.chosen.connect(func(id: StringName, text: String) -> void:
		var t := text.strip_edges()
		if id != &"add" or t == "":
			return
		var invite := CreatorServers.invite_of(t)
		var origin := String(invite.origin) if not invite.is_empty() else CreatorServer.origin_of(t)
		if origin == "":
			Snackbar.say(tr("That isn't a server address or an invite link."))
			return
		var r: Dictionary
		if invite.is_empty():
			r = await p.add_server(origin)
		else:
			r = await p.join(invite)
		if r.ok:
			Snackbar.say(tr("You can publish to %s now") % CreatorServer.host_of(origin), "", Callable(), Snackbar.SHORT)
			sheet.use_server(origin))
	d.open()


## Someone published since this project last did (the publish was refused).
func _conflict() -> void:
	var p := model.publisher
	await p.refresh()
	var revs := p.revisions()
	var by: String = revs[0].by if not revs.is_empty() else tr("someone")
	var d := Dialog.make(tr("Someone published a newer version"),
		tr("Since you last published, %s made revision %d live. Replace it with yours, or open theirs as a copy to compare.")
		% [by, int(p.space.get("live", 0))])
	d.add_action(Dialog.CANCEL, tr("Not now"))
	d.add_action(&"theirs", tr("Open theirs as a copy"))
	d.add_action(&"replace", tr("Replace theirs"), &"danger")
	d.chosen.connect(func(id: StringName, _t: String) -> void:
		if id == &"replace":
			sheet.replace_theirs()
		elif id == &"theirs":
			var copy := await p.open_theirs()
			if copy != "":
				sheet.close()
				model.open(copy)
				Snackbar.say(tr("Opened their version as a copy"), "", Callable(), Snackbar.SHORT))
	d.open()


## Deleting takes the space offline for everyone, so it asks first.
func _delete() -> void:
	var p := model.publisher
	var path := String(p.link.path)
	var host := CreatorServer.host_of(String(p.link.origin))
	var d := Dialog.confirm(tr("Delete %s from %s?") % [path, host],
		tr("Nobody can open it any more. The space stays on this device, and the server's host can bring it back for %d days.")
		% Contract.DELETED_SPACE_DAYS, tr("Delete"), &"danger")
	d.chosen.connect(func(id: StringName, _t: String) -> void:
		if id == &"ok" and (await p.delete_space()).ok:
			Snackbar.say(tr("Deleted %s from %s") % [path, host], "", Callable(), Snackbar.SHORT))
	d.open()
