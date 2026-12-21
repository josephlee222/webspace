class_name PersonCard
extends Sheet
## One person in the room (v0.3 M15.9-M15.11, mockup "Person card"): a
## PersonHeader with their built-in avatar's portrait (else their
## initial), name, key tag and role, then Mute, Block and Report; a moderator
## also gets Kick and Mute in this space for people they outrank. A tap on
## a people row or on a name in the chat history opens it
## (ChatModel.person_requested). Mute and Block stay on this device;
## Report and the moderator actions go to the room's server, and the answer
## shows as a snackbar.
##
## Opened from the People list it is a step into it (v0.3.1): a Back arrow
## in its header returns to the list (back_to_people).

## Report reasons, as the server takes them (internal/moderation Reasons).
const REASONS := [
	[&"spam", "Spam"],
	[&"harassment", "Harassment or bullying"],
	[&"inappropriate", "Inappropriate name, avatar or chat"],
	[&"cheating", "Cheating"],
	[&"other", "Something else"],
]
## Server limit on a report's note (moderation.MaxNoteRunes).
const NOTE_CHARS := 500

var model: ChatModel
## The person shown (their room id), 0 when closed.
var person_id := 0
var tag_chip: StatusChip
var role_chip: StatusChip
var you_label: Label
var actions: HFlowContainer
var mute_button: Button
var block_button: Button
var report_button: Button
var mod_box: VBoxContainer
var kick_button: Button
var room_mute_button: Button
var footnote: Label
## The People list, when the card can step back to it: is_open() says
## whether it was open as a person was picked, open() goes back to it.
var people: Sheet
## The last dialog opened (tests).
var dialog: Dialog
## The reason picked in the open report dialog.
var reason := &""

var _body: VBoxContainer


func _init(chat: ChatModel, people_list: Sheet = null) -> void:
	super()
	name = "PersonCard"
	model = chat
	people = people_list
	var head := header as PersonHeader
	tag_chip = B.named(head.add_chip(StatusChip.make("", &"key-round")), "Tag") as StatusChip
	B.data(tag_chip)  # a key's short tag
	role_chip = B.named(head.add_chip(StatusChip.make("", &"", &"accent")), "Role") as StatusChip
	you_label = B.named(Text.caption("This is you."), "You") as Label
	mute_button = B.named(B.button("Mute", &"tonal", _toggle_mute), "Mute")
	block_button = B.named(B.button("Block", &"tonal", _toggle_block), "Block")
	report_button = B.named(B.button("Report", &"tonal", open_report, &"danger"), "Report")
	actions = B.flow(&"xs", [mute_button, block_button, report_button])
	kick_button = B.named(B.button("Kick", &"tonal", confirm_kick, &"danger"), "Kick")
	room_mute_button = B.named(B.button("Mute in this space", &"tonal", _toggle_room_mute, &"danger"), "RoomMute")
	mod_box = B.named(B.vbox(&"xs", [HSeparator.new(), Text.caption("You moderate this space"),
		B.flow(&"xs", [kick_button, room_mute_button])]), "Moderator") as VBoxContainer
	footnote = Text.wrapped(
		"Mute and Block stay on this device for this server. Report sends the room's last 20 chat lines to the space's host.",
		&"small")
	_body = B.vbox(&"", [you_label, actions, mod_box, footnote])
	var scroll := B.named(B.scroll(_body), "Scroll")
	content.add_child(scroll)
	ScrollFade.attach(scroll)  # more below the sheet's edge on phones held sideways
	fit_to = _body
	bottom_max_width = UiTokens.BOTTOM_SHEET_MAX
	model.person_requested.connect(show_person)
	model.people_changed.connect(_on_people_changed)
	closed.connect(func() -> void: person_id = 0)
	header.back.connect(back_to_people)


func _make_header() -> SheetHeader:
	return PersonHeader.new()


## A built-in avatar's portrait ("builtin:ada"), or null: a shared custom
## avatar has none here, so the card shows the initial.
static func portrait_of(avatar_url: String) -> Texture2D:
	if not avatar_url.begins_with("builtin:"):
		return null
	return AvatarCatalog.portrait(StringName(avatar_url.trim_prefix("builtin:")))


## Back to the People list it was opened from.
func back_to_people() -> void:
	close()
	if people:
		people.open()


## Opens the card for `id` (someone here).
func show_person(id: int) -> void:
	if model.person(id).is_empty():
		return
	person_id = id
	# Picked in the People list (still open, it closes after this): a step
	# into it, with a way back.
	header.back_button.visible = people != null and people.is_open()
	render()
	if not is_open():
		open()


func render() -> void:
	var p := model.person(person_id)
	if p.is_empty():
		return
	var key := str(p.get("key", ""))
	(header as PersonHeader).show_person(str(p.get("shown", p.get("name", ""))), key,
		portrait_of(str(p.get("avatar_url", ""))))
	(header as PersonHeader).avatar.set_person(str(p.get("name", "")), key)  # the initial of the name, not its tag
	tag_chip.text = str(p.get("tag", ""))
	tag_chip.visible = tag_chip.text != ""
	var role := str(p.get("role", ""))
	role_chip.visible = role != ""
	role_chip.text = ChatLine.role_text(role)
	role_chip.tone = &"warn" if role == "owner" else &"accent"
	var you := model.is_you(person_id)
	you_label.visible = you
	actions.visible = not you
	footnote.visible = not you
	mute_button.text = tr("Unmute") if p.get("muted", false) else tr("Mute")
	block_button.text = tr("Unblock") if p.get("blocked", false) else tr("Block")
	mod_box.visible = not you and model.can_moderate(person_id)
	room_mute_button.text = tr("Unmute in this space") if model.is_room_muted(key) else tr("Mute in this space")


func _on_people_changed() -> void:
	if person_id == 0:
		return
	if model.person(person_id).is_empty():
		close()  # they left
	else:
		render()


func _shown_name() -> String:
	return title


func _toggle_mute() -> void:
	model.mute(person_id, not model.is_muted(person_id))


func _toggle_block() -> void:
	if model.is_blocked(person_id):
		model.block(person_id, false)
	else:
		confirm_block()


## Asks before blocking: their avatar and words go away on this server.
func confirm_block() -> Dialog:
	var id := person_id
	dialog = Dialog.confirm(tr("Block %s?") % _shown_name(),
		"You won't see them or their messages on this server. Unblock them in Settings > Identity.",
		"Block", &"danger")
	dialog.chosen.connect(func(choice: StringName, _t: String) -> void:
		if choice == &"ok":
			model.block(id, true)
			close())
	dialog.open()
	return dialog


## Asks why, with an optional note, then sends the report.
func open_report() -> Dialog:
	var id := person_id
	dialog = Dialog.make(tr("Report %s") % _shown_name(),
		"The space's host gets your report with the room's last 20 chat lines. They won't see who sent it.")
	var reasons := MenuList.new()
	reasons.name = "Reasons"
	for r: Array in REASONS:
		reasons.add_item(r[0], r[1], &"", "", false)
	reason = &""
	reasons.picked.connect(func(picked: StringName) -> void:
		reason = picked
		for r: Array in REASONS:
			reasons.set_checked(r[0], r[0] == picked)
		dialog.action(&"send").disabled = false)
	dialog.add_content(reasons)
	var note := dialog.add_field("", "", tr("Anything else the host should know (optional)"))
	note.edit.max_length = NOTE_CHARS
	dialog.add_action(Dialog.CANCEL, "Cancel")
	dialog.add_action(&"send", "Send report", &"accent").disabled = true
	dialog.chosen.connect(func(choice: StringName, text: String) -> void:
		if choice == &"send" and reason != &"":
			_send_report(id, String(reason), text.strip_edges()))
	dialog.open()
	return dialog


func _send_report(id: int, why: String, note: String) -> void:
	var r: Dictionary = await model.report(id, why, note)
	_say(tr("Report sent. Thanks for looking out for this space.") if r.ok else answer_text(r))


## Asks before removing someone from the room.
func confirm_kick() -> Dialog:
	var id := person_id
	dialog = Dialog.confirm(tr("Kick %s?") % _shown_name(), "They leave this room now. They can come back later.",
		"Kick", &"danger")
	dialog.chosen.connect(func(choice: StringName, _t: String) -> void:
		if choice == &"ok":
			_moderate(id, "kick"))
	dialog.open()
	return dialog


func _toggle_room_mute() -> void:
	var key := str(model.person(person_id).get("key", ""))
	_moderate(person_id, "unmute" if model.is_room_muted(key) else "mute")


func _moderate(id: int, action: String) -> void:
	var r: Dictionary = await model.moderate(id, action)
	if not r.ok:
		_say(answer_text(r))
		return
	match action:
		"kick":
			_say(tr("Removed from this room."))
			close()
		"mute":
			_say(tr("Muted in this space: their messages no longer reach anyone."))
		_:
			_say(tr("They can chat in this space again."))
	if is_open():
		render()


## A reply to what the person just did: shown at once.
static func _say(text: String) -> void:
	Snackbar.say(text, "", Callable(), Snackbar.LONG, true)


## What a failed answer means, in words (server codes from
## internal/moderation).
static func answer_text(r: Dictionary) -> String:
	match str(r.get("error", "")):
		"rate_limited":
			return TranslationServer.translate("Too many at once. Try again in a while.")
		"reports_off":
			return TranslationServer.translate("This server doesn't take reports.")
		"not_found":
			return TranslationServer.translate("They're no longer in this room.")
		"forbidden":
			return TranslationServer.translate("Your role can't do that to them.")
		"unauthorized":
			return TranslationServer.translate("Your room session ended. Join again and retry.")
	return TranslationServer.translate("Couldn't reach the server. Try again.")
