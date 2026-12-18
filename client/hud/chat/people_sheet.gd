class_name PeopleSheet
extends Sheet
## Who is here (plans M4.9, K2; split from ChatPanel in S4): a row per
## person with their initial, "You" on your own row and a Mute switch on
## the others; alone, a line that says how to invite someone.
## render() fills it from a ChatModel. On phones it is only as tall as its
## rows and no wider than BOTTOM_SHEET_MAX, so the world stays in view
## (v0.2 device check: a bottom sheet of 60% hid half the space).

var list: VBoxContainer
var model: ChatModel


func _init() -> void:
	super()
	name = "People"
	title = "People here"
	list = B.vbox(&"Tight")
	var scroll := B.named(B.scroll(list), "Scroll")
	content.add_child(scroll)
	ScrollFade.attach(scroll)  # more people below the sheet's edge
	fit_to = list
	bottom_max_width = UiTokens.BOTTOM_SHEET_MAX


func render(chat: ChatModel) -> void:
	model = chat
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	for u: Dictionary in chat.people:
		var you := chat.is_you(u.id)
		# A person's name is data; the row's own words are translated here.
		var row := B.named(B.data(ListRow.make(u.get("shown", u.name), tr("You") if you else "")), "Person%d" % u.id) as ListRow
		row.set_leading(PersonChip.initial(u.name, str(u.get("key", ""))))
		if you:
			row.clickable = false
		else:
			row.add_value(tr("Mute"))
			var sw := row.add_switch(chat.is_muted(u.id))
			var id: int = u.id
			sw.toggled.connect(func(on: bool) -> void: chat.mute(id, on))
		list.add_child(row)
	if chat.people.size() <= 1:
		var alone := Text.wrapped(tr("Just you here. People who open this space join you: share its address to invite someone."), &"MutedLabel")
		list.add_child(B.named(B.pad(&"Pad12", alone), "Alone"))  # lined up with the rows' text
