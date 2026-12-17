class_name PeopleSheet
extends Sheet
## Who is here (plans M4.9, K2; split from ChatPanel in S4): a row per
## person with their initial, "You" on your own row and a Mute switch on
## the others; alone, an empty state that says how to invite someone.
## render() fills it from a ChatModel.

var list: VBoxContainer
var model: ChatModel


func _init() -> void:
	super()
	name = "People"
	title = "People here"
	list = B.vbox(&"Tight")
	var scroll := B.named(B.scroll(list), "Scroll")
	content.add_child(scroll)


func render(chat: ChatModel) -> void:
	model = chat
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	for u: Dictionary in chat.people:
		var you := chat.is_you(u.id)
		var row := B.named(ListRow.make(u.name, "You" if you else ""), "Person%d" % u.id) as ListRow
		row.set_leading(PersonChip.initial(u.name, str(u.get("key", ""))))
		if you:
			row.clickable = false
		else:
			row.add_value("Mute")
			var sw := row.add_switch(chat.is_muted(u.id))
			var id: int = u.id
			sw.toggled.connect(func(on: bool) -> void: chat.mute(id, on))
		list.add_child(row)
	if chat.people.size() <= 1:
		list.add_child(B.named(EmptyState.make(&"users", "Just you here",
			"People who open this space join you. Share its address to invite someone."), "Alone"))
