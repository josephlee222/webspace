extends GutTest
## v0.3 M15-C: roles, blocks, reports and moderation (PresenceSync,
## PeopleApi, BlockList), the person card, the people list, Settings >
## Identity's blocked people, the welcome card and the backup nudge.


class FakeRoom:
	extends RefCounted
	var saves := false

	func get_session_token() -> String:
		return "tok"

	func get_space_saves() -> bool:
		return saves

	func stop() -> void:
		pass


const ORIGIN := "https://spaces.example"

var _dir := ""
## [method, path, body] of each PeopleApi call.
var _calls: Array = []
## path -> answer for the fake server; missing paths answer {ok}.
var _answers := {}


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-people-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	_calls = []
	_answers = {}
	Snackbar.clear_all()


func after_each() -> void:
	Snackbar.clear_all()
	if DirAccess.dir_exists_absolute(_dir):
		for f in DirAccess.get_files_at(_dir):
			DirAccess.remove_absolute(_dir.path_join(f))
		DirAccess.remove_absolute(_dir)


func _fake(method: int, path: String, body: Dictionary) -> Dictionary:
	_calls.append([method, path, body])
	return _answers.get(path, {ok = true, status = 200, error = "", message = "", body = {}})


## You (1, a moderator), Bo (2) and Cy (3, the owner), in a room on ORIGIN.
func _presence() -> PresenceSync:
	var p := PresenceSync.new()
	p.people.blocks = BlockList.new(_dir.path_join("blocked.cfg"))
	add_child_autofree(p)
	p.room = FakeRoom.new()
	p.people.api.origin = ORIGIN
	p.people.api.fake = _fake
	p.people._users = {1: {id = 1, name = "Me", key = "kme"}, 2: {id = 2, name = "Bo", key = "kbo"},
		3: {id = 3, name = "Cy", key = "kcy"}}
	p.people.your_id = 1
	p.people.roles = {"kme": "moderator", "kcy": "owner"}
	return p


func _chat(p: PresenceSync) -> ChatModel:
	var m := ChatModel.new()
	m.attach(p)
	return m


# --- block list --------------------------------------------------------------


func test_block_list_keeps_blocks_per_server() -> void:
	var path := _dir.path_join("blocked.cfg")
	var b := BlockList.new(path)
	watch_signals(b)
	b.set_blocked(ORIGIN, "kbo", "Bo", true)
	assert_signal_emit_count(b, "changed", 1)
	assert_true(b.is_blocked(ORIGIN, "kbo"))
	assert_false(b.is_blocked("https://other.example", "kbo"), "only on that server")
	b.set_blocked(ORIGIN, "kbo", "Bo", true)
	assert_signal_emit_count(b, "changed", 1, "blocking twice changes nothing")
	var again := BlockList.new(path)
	assert_true(again.is_blocked(ORIGIN, "kbo"), "kept on the device")
	assert_eq(again.all()[0].name, "Bo")
	assert_eq(again.all()[0].host, "spaces.example")
	again.set_blocked(ORIGIN, "kbo", "", false)
	assert_false(BlockList.new(path).is_blocked(ORIGIN, "kbo"), "unblocked")
	b.set_blocked("", "k", "x", true)
	assert_false(b.is_blocked("", "k"), "no server, no block")


# --- people api --------------------------------------------------------------


func test_people_api_reads_roles_and_errors() -> void:
	var api := PeopleApi.new()
	add_child_autofree(api)
	api.fake = func(_m: int, _p: String, _b: Dictionary) -> Dictionary:
		return {ok = true, body = {owner = ["a"], moderator = ["a", "b"]}}
	var roles: Dictionary = await api.roles()
	assert_eq(roles, {"a": "owner", "b": "moderator"}, "owner wins over moderator")
	var bad := PeopleApi._answer(429, '{"error":"rate_limited","message":"slow down"}')
	assert_false(bad.ok)
	assert_eq(bad.error, "rate_limited")
	assert_eq(bad.message, "slow down")
	assert_eq(PeopleApi._answer(502, "<html>").error, "http_502")
	assert_true(PeopleApi._answer(200, "{}").ok)
	var offline := PeopleApi.new()
	add_child_autofree(offline)
	var r: Dictionary = await offline.report("k", "spam", "")
	assert_eq(r.error, "network", "no server: nothing sent")


# --- presence ----------------------------------------------------------------


func test_roles_rank_who_may_moderate() -> void:
	var p := _presence()
	assert_eq(p.people.role_of(3), "owner")
	assert_eq(p.people.role_of(2), "")
	assert_true(p.people.can_moderate(2), "a moderator over a visitor")
	assert_false(p.people.can_moderate(3), "not over the owner")
	assert_false(p.people.can_moderate(1), "not yourself")
	p.people.roles = {}
	assert_false(p.people.can_moderate(2), "visitors moderate nobody")


func test_blocked_people_vanish_and_their_chat_is_dropped() -> void:
	var p := _presence()
	var chat := _chat(p)
	p.people.block(2)
	assert_true(p.people.is_blocked(2))
	assert_false(p.people.shows_custom(2), "no shared avatar either")
	p._handle({type = "chat", id = 2, name = "Bo", text = "hi"})
	assert_eq(chat.lines.size(), 0, "a blocked person's chat never shows")
	p._handle({type = "chat", id = 3, name = "Cy", text = "hello"})
	assert_eq(chat.lines.size(), 1)
	assert_eq(chat.lines[0].role, "owner", "the line knows the owner")
	assert_true(chat.person(2).blocked, "the people list says so")
	p.people.block(2, false)
	assert_false(chat.person(2).blocked)


func test_a_moderators_mute_shows_as_a_note() -> void:
	var p := _presence()
	var chat := _chat(p)
	p._handle({type = "error", code = PresenceSync.ERROR_NOT_ALLOWED, message = PresenceSync.MUTED_MESSAGE})
	assert_eq(chat.lines.size(), 1)
	assert_eq(chat.lines[0].who, "", "a note from the app")
	assert_eq(chat.lines[0].text, "A moderator muted you in this room.")


func test_reports_and_moderation_go_to_the_server() -> void:
	var p := _presence()
	var chat := _chat(p)
	var r: Dictionary = await chat.report(2, "spam", "buy coins")
	assert_true(r.ok)
	assert_eq(_calls[-1][1], PeopleApi.REPORT)
	assert_eq(_calls[-1][2], {key = "kbo", reason = "spam", note = "buy coins"})
	r = await chat.moderate(2, "mute")
	assert_true(r.ok)
	assert_eq(_calls[-1][2], {action = "mute", key = "kbo"})
	assert_true(chat.is_room_muted("kbo"), "the card offers Unmute next")
	await chat.moderate(2, "unmute")
	assert_false(chat.is_room_muted("kbo"))


# --- person card -------------------------------------------------------------


func _card() -> Array:
	var p := _presence()
	var chat := _chat(p)
	var card := PersonCard.new(chat)
	add_child_autofree(card)
	return [p, chat, card]


func test_person_card_shows_who_and_what_you_may_do() -> void:
	var parts := _card()
	var chat: ChatModel = parts[1]
	var card: PersonCard = parts[2]
	chat.person_requested.emit(2)
	assert_true(card.is_open())
	assert_eq(card.title, "Bo")
	assert_eq(card.tag_chip.text, PersonNames.key_tag("kbo"))
	assert_false(card.role_chip.visible, "no role")
	assert_true(card.actions.visible)
	assert_true(card.mod_box.visible, "you moderate Bo")
	card.show_person(3)
	assert_eq(card.role_chip.text, "Owner")
	assert_false(card.mod_box.visible, "nobody moderates the owner")
	card.show_person(1)
	assert_true(card.you_label.visible, "your own card")
	assert_false(card.actions.visible)


func test_person_card_mutes_blocks_and_reports() -> void:
	var parts := _card()
	var p: PresenceSync = parts[0]
	var card: PersonCard = parts[2]
	card.show_person(2)
	card.mute_button.pressed.emit()
	assert_true(p.people.is_muted(2))
	assert_eq(card.mute_button.text, "Unmute")
	card.block_button.pressed.emit()
	assert_not_null(card.dialog, "blocking asks first")
	card.dialog.choose(&"ok")
	assert_true(p.people.is_blocked(2))
	assert_false(card.is_open(), "the card closes on a block")
	card.show_person(3)
	var d := card.open_report()
	assert_true(d.action(&"send").disabled, "a reason first")
	(d.find_child("Reasons", true, false) as MenuList).picked.emit(&"harassment")
	assert_false(d.action(&"send").disabled)
	d.field.text = "  rude  "
	d.choose(&"send")
	await wait_process_frames(2)
	assert_eq(_calls[-1][2], {key = "kcy", reason = "harassment", note = "rude"})
	assert_eq(Snackbar.current().label.text, "Report sent. Thanks for looking out for this space.")


func test_kick_asks_then_says_what_the_server_said() -> void:
	var parts := _card()
	var card: PersonCard = parts[2]
	card.show_person(2)
	_answers[PeopleApi.MODERATE] = {ok = false, status = 403, error = "forbidden", message = "", body = {}}
	card.confirm_kick().choose(&"ok")
	await wait_process_frames(2)
	assert_eq(_calls[-1][2], {action = "kick", key = "kbo"})
	assert_eq(Snackbar.current().label.text, "Your role can't do that to them.")
	assert_eq(PersonCard.answer_text({error = "reports_off"}), "This server doesn't take reports.")
	assert_eq(PersonCard.answer_text({error = "network"}), "Couldn't reach the server. Try again.")


func test_people_rows_show_roles_and_open_cards() -> void:
	var parts := _card()
	var chat: ChatModel = parts[1]
	var card: PersonCard = parts[2]
	var sheet := PeopleSheet.new()
	add_child_autofree(sheet)
	chat.mute(2, true)
	sheet.render(chat)
	var bo := sheet.list.find_child("Person2", true, false) as ListRow
	var cy := sheet.list.find_child("Person3", true, false) as ListRow
	assert_null(bo.find_child("Role", true, false))
	assert_eq((cy.find_child("Role", true, false) as StatusChip).text, "Owner")
	assert_lt(bo.title_label.modulate.a, 1.0, "a muted row is dimmed")
	bo.pressed.emit()
	assert_eq(card.person_id, 2, "a row opens the card")


func test_names_in_the_history_open_cards() -> void:
	var parts := _card()
	var chat: ChatModel = parts[1]
	var card: PersonCard = parts[2]
	var got: Array = []
	var label := ChatLine.make({who = "Cy", text = "hi", key = "kcy", mention = false, role = "owner"}, false, false,
		func(key: String) -> void: got.append(key))
	add_child_autofree(label)
	assert_eq(ChatLine.text_of(label), "Cy · Owner: hi")
	(label as RichTextLabel).meta_clicked.emit("kcy")
	assert_eq(got, ["kcy"])
	assert_true(chat.request_person_by_key("kcy"))
	assert_eq(card.person_id, 3)
	assert_false(chat.request_person_by_key("gone"), "people who left have no card")


# --- settings ----------------------------------------------------------------


func test_settings_identity_lists_blocked_people() -> void:
	var p := _presence()
	Services.provide(Services.PRESENCE, p)
	p.people.block(2)
	var model := SettingsModel.new()
	var list := model.blocked()
	assert_eq(list.size(), 1)
	assert_eq(list[0].tag, PersonNames.key_tag("kbo"))
	model.unblock(list[0].origin, list[0].key)
	assert_false(p.people.is_blocked(2))
	Services.restore(Services.PRESENCE)


# --- welcome and backup nudge -------------------------------------------------


func _with_settings() -> void:
	Settings.open(_dir.path_join("settings.cfg"))


func test_welcome_card_saves_a_name_and_avatar_once() -> void:
	_with_settings()
	var model := StartModel.new()
	var card := WelcomeCard.new(model)
	add_child_autofree(card)
	card.render()
	assert_true(card.visible, "first launch")
	assert_eq(card.name_field.text, "", "the default name is not filled in")
	assert_gt(card.avatars.tiles().size(), 1)
	card.name_field.text = "  Grace  "
	var pick := card.avatars.tiles()[-1].id
	card.avatars.choose(pick)
	card.done_button.pressed.emit()
	assert_eq(Settings.get_value(UserSettings.DISPLAY_NAME), "Grace")
	assert_eq(Settings.get_value(UserSettings.AVATAR), String(pick))
	card.render()
	assert_false(card.visible, "never again")
	Settings.open(UserSettings.PATH)


func test_skip_keeps_the_defaults() -> void:
	_with_settings()
	var model := StartModel.new()
	model.skip_welcome()
	assert_true(model.welcome().is_empty())
	assert_eq(Settings.get_value(UserSettings.DISPLAY_NAME), UserSettings.DEFAULTS[UserSettings.DISPLAY_NAME])
	Settings.open(UserSettings.PATH)


func test_backup_nudge_comes_once_for_a_saving_space() -> void:
	_with_settings()
	var p := _presence()
	p.identity = IdentityStore.new(_dir.path_join("seeds.cfg"))
	var nudge := AppBackupNudge.new(p)
	add_child_autofree(nudge)
	(p.room as FakeRoom).saves = true
	p._handle({type = "state", state = "joined", message = ""})
	assert_eq(Notice.notices().size(), 1, "a space that saves: back up, under the top bar")
	assert_true(bool(Settings.get_value(UserSettings.BACKUP_NUDGED)))
	Snackbar.clear_all()
	p._handle({type = "state", state = "joined", message = ""})
	assert_eq(Notice.notices().size(), 0, "only once")
	Settings.open(UserSettings.PATH)
