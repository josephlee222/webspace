class_name CreatorRevisionsView
extends VBoxContainer
## A published space's history and who may change it (0.4.0 M23.21, in the
## Publish sheet): each revision with when and by whom, the live one marked
## and the others with Make live (a rollback); then the editors (people
## who may also publish it), each with Remove, and a field to add one by
## their key. Controls the server wouldn't allow (space.can) are hidden.

var model: CreatorModel
var list: VBoxContainer
var editors_box: VBoxContainer
var editors: VBoxContainer
var add_field: TextField
var _shown := []  # [space hash, busy] the rows show


func _init(m: CreatorModel) -> void:
	name = "Revisions"
	theme_type_variation = &"SnugVBox"
	model = m
	list = B.named(B.vbox(&"Tight"), "List") as VBoxContainer
	editors = B.named(B.vbox(&"Tight"), "Editors") as VBoxContainer
	add_field = TextField.new()
	add_field.name = "AddEditor"
	add_field.placeholder = tr("Paste their key to add an editor")
	add_field.clearable = false
	add_field.set_action(&"user-plus", tr("Add editor"), _add, true)
	add_field.submitted.connect(func(_t: String) -> void: _add())
	B.data(add_field.edit)
	editors_box = B.vbox(&"Snug", [B.gap(&"sm"), Text.heading(tr("Editors")),
		Text.caption(tr("They can publish this space too. They find their key in Settings, Identity.")), editors, add_field])
	B.add(self, [Text.heading(tr("Revisions")), list, editors_box])


## Shows `space` (the server's view of it, {} for none).
func show_space(space: Dictionary) -> void:
	var p := model.publisher
	var working := p != null and p.busy()
	var shown := [space.hash(), working]
	if shown == _shown:
		return
	_shown = shown
	_clear(list)
	_clear(editors)
	if space.is_empty() or p == null:
		return
	var can: Dictionary = space.get("can", {})
	for r in p.revisions():
		var title := tr("Revision %d") % r.n
		var line := tr("%s by %s, %s") % [r.when, r.by, String.humanize_size(r.bytes)]
		var row := ListRow.make(title, line, &"history")
		row.name = "Revision%d" % r.n
		B.data(row.subtitle_label)
		if r.live:
			row.add_trailing(StatusChip.make(tr("Live"), &"circle-check", &"good"))
		elif bool(can.get("rollback", false)):
			var n: int = r.n
			var b := B.button(tr("Make live"), &"TextButton", func() -> void: p.rollback(n))
			b.disabled = working
			row.add_trailing(b)
		list.add_child(row)
	editors_box.visible = bool(can.get("editors", false))
	var keys: Array = space.get("editors", [])
	if keys.is_empty():
		editors.add_child(Text.caption(tr("No editors yet.")))
	for k: String in keys:
		var row := ListRow.make(p.who(k), "", &"user")
		row.name = "Editor_" + k.left(8)
		B.data(row.title_label)
		var key := k
		var remove := IconButton.make(&"user-x", tr("Remove editor"), func() -> void:
			var rest := (space.get("editors", []) as Array).duplicate()
			rest.erase(key)
			p.set_editors(rest))
		remove.disabled = working
		row.add_trailing(remove)
		editors.add_child(row)
	add_field.read_only = working


func _add() -> void:
	var k := add_field.text.strip_edges()
	var p := model.publisher
	if k == "" or p == null:
		return
	var keys := (p.space.get("editors", []) as Array).duplicate()
	if not keys.has(k):
		keys.append(k)
	add_field.text = ""
	await p.set_editors(keys)


static func _clear(box: Node) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
