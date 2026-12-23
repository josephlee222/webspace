class_name SpaceInfoScreen
extends Screen
## About this space, from the app menu or the site panel: a side panel (a
## bottom sheet on a phone held upright) with its title and description, who
## made it, what it was remixed from (each opens) and who is here; then
## "Make your own version", where its maker allows that: Remix, or Ask to
## remix with a short message.
##
## Router.open(&"space_info", {url, title, description, credits, in_room,
## people, picture}).

const SIDE_DP := 400.0
const ICON_DP := 20.0

var sheet: Sheet
var description: Label
var facts: VBoxContainer
var facts_card: PanelContainer
var card: PanelContainer
var card_text: Label
var note: TextArea
var note_help: Label
var failure: Banner
var action: Button
var share: IconButton
var _from_sheet := false


func make_model() -> ScreenModel:
	return SpaceInfoModel.new()


func build() -> void:
	sheet = B.named(Sheet.new(), "SpaceInfo") as Sheet
	sheet.sheet_fraction = 0.85
	sheet.side_width = SIDE_DP
	sheet.closed.connect(func() -> void:
		_from_sheet = true
		close()
		_from_sheet = false)
	sheet.visibility_changed.connect(func() -> void:
		if not sheet.visible and not is_open():
			hide())
	add_child(sheet)
	B.data(sheet.title_label)
	description = B.named(B.data(Text.wrapped("")), "Description") as Label
	facts = B.named(B.vbox(&"none"), "Facts") as VBoxContainer
	card_text = B.named(B.data(Text.wrapped("", &"small")), "RemixText") as Label
	note = B.named(TextArea.make(tr("What would you like to make?"), Contract.MAX_REMIX_MESSAGE), "Note") as TextArea
	note.text_changed.connect(func(t: String) -> void: (model as SpaceInfoModel).message = t)
	note.submitted.connect(func(_t: String) -> void: _act())
	note_help = B.data(Text.wrapped("", &"caption")) as Label
	failure = B.named(Banner.make(&"danger", ""), "Failure") as Banner
	B.data(failure.label)
	action = B.named(B.button("", &"filled", _act, &"accent"), "Action") as Button
	card = B.named(B.card(B.pad(&"lg", B.vbox(&"md", [Text.heading(tr("Make your own version")), card_text, note, note_help,
		failure, action]))), "Remix") as PanelContainer
	share = B.named(IconButton.make(&"share-2", tr("Share"), func() -> void: (model as SpaceInfoModel).share()), "Share") as IconButton
	sheet.header.actions.add_child(share)
	facts_card = B.named(B.card(facts), "FactsCard") as PanelContainer
	B.add(sheet.add_scroll_body(), [description, facts_card, card])
	B.spacing(sheet.fit_to, &"lg")
	Bind.on(self, model.changed, refresh)


func enter(args: Dictionary) -> void:
	(model as SpaceInfoModel).set_from(args)
	refresh()


func present() -> void:
	show()
	sheet.edge = Sheet.Edge.AUTO
	sheet.open()


func conceal() -> void:
	if not _from_sheet:
		sheet.close()


func refresh() -> void:
	if not _built:
		return
	var m := model as SpaceInfoModel
	sheet.title = m.title
	description.text = m.description
	description.visible = m.description != ""
	for c in facts.get_children():
		facts.remove_child(c)
		c.queue_free()
	for f in m.facts():
		facts.add_child(_fact(f))
	facts_card.visible = facts.get_child_count() > 0
	_show_card(m)


## One line: its icon and words; one with an address opens it.
func _fact(f: Dictionary) -> ListRow:
	var row := B.data(ListRow.make(f.text, f.detail, f.icon)) as ListRow
	row.clickable = f.address != ""
	if row.clickable:
		row.add_chevron()
		row.pressed.connect(func() -> void: (model as SpaceInfoModel).open_credit(f.address))
	return row


func _show_card(m: SpaceInfoModel) -> void:
	var state := m.remix_state()
	card.visible = state != SpaceInfoModel.Remix.NONE
	card_text.text = m.remix_text()
	var asking := state == SpaceInfoModel.Remix.ASK
	note.visible = asking
	note.read_only = m.busy
	if note.text != m.message:
		note.text = m.message
	note_help.visible = asking
	note_help.text = m.asks_as()
	failure.visible = m.failure != ""
	failure.text = m.failure
	action.disabled = m.busy
	action.visible = state in [SpaceInfoModel.Remix.ASK, SpaceInfoModel.Remix.ASKED, SpaceInfoModel.Remix.MAY]
	match state:
		SpaceInfoModel.Remix.ASK:
			_look(tr("Ask to remix"), &"send", &"filled")
		SpaceInfoModel.Remix.ASKED:
			_look(tr("Take the request back"), &"undo-2", &"outline")
		SpaceInfoModel.Remix.MAY:
			_look(tr("Getting the copy…") if m.busy else tr("Remix"), &"git-fork", &"filled")


func _look(text: String, icon: StringName, look: StringName) -> void:
	action.text = text
	B.look_of(action, look, &"accent" if look == &"filled" else &"neutral")
	B.icon(action, icon, ICON_DP)


func _act() -> void:
	var m := model as SpaceInfoModel
	match m.remix_state():
		SpaceInfoModel.Remix.ASK:
			m.ask()
		SpaceInfoModel.Remix.ASKED:
			m.take_back()
		SpaceInfoModel.Remix.MAY:
			m.remix()
