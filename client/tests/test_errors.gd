extends GutTest
## Error pages and room problems (plan M6.16).

var _runtime: SpaceRuntime


func before_each() -> void:
	_runtime = SpaceRuntime.new()
	add_child_autofree(_runtime)


func test_every_kind_has_words_and_actions() -> void:
	var kinds: Array = Array(SpaceRuntime.ERROR_KINDS) + PresenceSync.PROBLEM_KINDS
	for kind: String in kinds:
		assert_true(ErrorCatalog.has(kind), "%s is in the catalogue" % kind)
		var d := ErrorCatalog.describe(kind, "https://example.com/plaza", "", {"title": "Plaza"})
		assert_ne(d.title, "", kind)
		assert_false("{" in d.text, "%s fills every blank: %s" % [kind, d.text])
		assert_between((d.actions as Array).size(), 1, 2, "%s has one or two actions" % kind)
		for a: String in d.actions:
			assert_true(ErrorCatalog.ACTIONS.has(a), "%s action %s has a label" % [kind, a])
		assert_true(UiIcons.has(d.icon), "%s icon %s is bundled" % [kind, d.icon])
		assert_true(d.tone in [&"muted", &"warn", &"danger", &"accent"], kind)


func test_texts_name_the_host() -> void:
	var d := ErrorCatalog.describe("network", "https://city.example.org:8443/city#gate", "timeout")
	assert_string_contains(d.text, "city.example.org:8443")
	assert_string_contains(d.details, "timeout")
	assert_true(d.retry, "network errors retry by themselves")


func test_typo_suggestions() -> void:
	var known := PackedStringArray(["https://webspace.cat2.link/plaza", "https://gallery.cat2.link/gallery"])
	assert_eq(ErrorCatalog.closest("https://webspace.cat2.link/plazza", known), known[0])
	assert_eq(ErrorCatalog.closest("webspace.cat2.link/plaz", known), known[0], "no scheme")
	assert_eq(ErrorCatalog.closest("https://other.example/x", known), "", "nothing close")
	var with := ErrorCatalog.describe("not_found", "https://webspace.cat2.link/plazza", "", {"suggestion": known[0]})
	assert_string_contains(with.text, "Did you mean webspace.cat2.link/plaza?")
	assert_has(with.actions, "open_suggestion")
	var without := ErrorCatalog.describe("not_found", "https://x.example/a")
	assert_does_not_have(without.actions, "open_suggestion", "no suggestion, no button")


func _page() -> ErrorScreen:
	var holder := _holder(Vector2(400, 800))
	var page := ErrorScreen.new()
	var m := ErrorModel.new()
	m.candidates = func() -> PackedStringArray: return PackedStringArray()
	m.use_runtime(_runtime)
	page.model = m
	holder.add_child(page)
	return page


func _show(page: ErrorScreen, kind: String, message: String, url: String) -> void:
	page.open({kind = kind, message = message, url = url})


func _holder(size: Vector2) -> Control:
	var holder := Control.new()
	holder.size = size
	add_child_autofree(holder)
	return holder


func test_page_lays_out_the_problem() -> void:
	var page := _page()
	_show(page, "not_secure", "", "http://example.com/plaza")
	assert_true(page.visible)
	assert_eq(page.title_label.text, "Not secure")
	assert_eq(page.buttons.get_child_count(), 2)
	assert_eq(page.button("try_https").theme_type_variation, &"AccentButton", "first action is the main one")
	assert_true(page.buttons.vertical, "stacked on a narrow screen")
	page.get_parent().size = Vector2(900, 600)
	page._fit()
	assert_false(page.buttons.vertical, "side by side when there's room")
	assert_false(page.details.visible)
	page.details_button.button_pressed = true
	assert_true(page.details.visible and page.copy_button.is_visible_in_tree(), "details open on tap")
	assert_string_contains(page.details_label.text, "example.com")
	# The icon disc is a kit Thumbnail in the problem's colour (U4).
	var info: Dictionary = page.model.info
	assert_eq(page.icon_disc.fallback_icon, StringName(info.icon))
	assert_eq(page.icon_disc.fallback_icon_color, Ui.color(info.tone))
	page.details_button.button_pressed = false
	assert_false(page.details.visible, "and close again")


func test_buttons_run_the_model() -> void:
	var page := _page()
	_show(page, "not_secure", "", "http://127.0.0.1:1/plaza")
	watch_signals(_runtime)
	page.button("try_https").pressed.emit()
	assert_signal_emitted(_runtime, "state_changed", "opening https://")


func test_network_errors_retry_when_the_server_answers() -> void:
	var page := _page()
	var m := page.model as ErrorModel
	var asked: Array[String] = []
	var answer := [false]
	m.probe = func(address: String, done: Callable) -> void:
		asked.append(address)
		done.call(answer[0])
	_show(page, "network", "connection refused", "https://127.0.0.1:1/plaza")
	assert_true(page.retry_label.visible, "says it will try again")
	m.wait = 0.0
	page._process(0.01)
	assert_eq(asked.size(), 1, "probed once")
	assert_true(m.retrying, "still down: it keeps trying")
	assert_almost_eq(m.wait, ErrorModel.BACKOFF[1], 0.01, "waits longer next time")
	answer[0] = true
	watch_signals(_runtime)
	m.wait = 0.0
	m.tick(0.01)
	assert_eq(asked.size(), 2)
	assert_signal_emitted(_runtime, "state_changed", "back online: opens the space again")


func test_closed_page_stops_trying() -> void:
	var page := _page()
	var m := page.model as ErrorModel
	var asked := [0]
	m.probe = func(_a: String, _d: Callable) -> void: asked[0] += 1
	_show(page, "network", "", "https://127.0.0.1:1/plaza")
	page.close()
	m.wait = 0.0
	m.tick(0.01)
	assert_eq(asked[0], 0, "no probes once it has gone")


func test_pages_without_retry_do_not_probe() -> void:
	var page := _page()
	var m := page.model as ErrorModel
	var asked := [0]
	m.probe = func(_a: String, _d: Callable) -> void: asked[0] += 1
	_show(page, "invalid_manifest", "bad json", "https://example.com/plaza")
	assert_false(page.retry_label.visible)
	m.tick(60.0)
	assert_eq(asked[0], 0)


func test_back_without_history_goes_home() -> void:
	var page := _page()
	watch_signals(page.model)
	_show(page, "http_error", "500", "https://example.com/plaza")
	page.model.run("back")
	assert_signal_emitted(page.model, "home_requested")


func test_storage_button_opens_storage_settings() -> void:
	var page := _page()
	watch_signals(page.model)
	_show(page, "too_large", "", "https://example.com/city")
	page.model.run("storage_settings")
	assert_signal_emitted_with_parameters(page.model, "settings_requested", ["storage"])


# --- room problems ------------------------------------------------------------

func _notice() -> Array:
	var presence := PresenceSync.new()
	add_child_autofree(presence)
	var notice := RoomNotice.new()
	_holder(Vector2(800, 400)).add_child(notice)
	notice.model.attach(presence)
	return [presence, notice]


func test_connection_lost_shows_a_banner_and_keeps_the_space() -> void:
	var pair := _notice()
	var presence: PresenceSync = pair[0]
	var notice: RoomNotice = pair[1]
	presence.problem.emit("connection_lost", "socket closed")
	assert_true(notice.banner.visible, "banner")
	assert_false(notice.card.visible, "no card for a reconnect")
	assert_string_contains(notice.banner_label.text, "reconnecting in 3 s")
	notice._process(1.2)
	assert_string_contains(notice.banner_label.text, "reconnecting in 2 s")
	assert_not_null(notice.button("retry_now"))
	presence.problem.emit("ok", "")
	assert_false(notice.banner.visible, "goes when the room is back")


func test_problem_cards() -> void:
	var pair := _notice()
	var presence: PresenceSync = pair[0]
	var notice: RoomNotice = pair[1]
	presence.problem.emit("needs_password", "")
	Motion.finish_now(notice.card)
	assert_true(notice.card.visible)
	assert_true(notice.password.visible, "password field")
	assert_not_null(notice.button("enter_password"))
	assert_true(notice.is_open(), "Back closes it first")
	presence.problem.emit("needs_password", "wrong")
	assert_string_contains(notice.card_text.text, "didn't work")
	presence.problem.emit("kicked", "bye")
	assert_false(notice.password.visible)
	assert_eq(notice.card_title.text, "You were removed")
	notice.run("keep_exploring")
	Motion.finish_now(notice.card)
	assert_false(notice.card.visible, "keep exploring closes the card")
	watch_signals(notice)
	presence.problem.emit("room_full", "")
	notice.run("leave")
	assert_signal_emitted(notice, "home_requested")
	# v0.3 M18.6: a space whose min_app is newer turns the app away; the
	# kick says so with a way to the update.
	watch_signals(presence)
	presence._handle({type = "kicked", code = PresenceSync.KICK_PROTOCOL_MISMATCH,
		message = "this space needs app 0.3.0 or newer (you have 0.2.1): please update the app"})
	assert_signal_emitted_with_parameters(presence, "problem",
		["app_too_old", "this space needs app 0.3.0 or newer (you have 0.2.1): please update the app"])
	Motion.finish_now(notice.card)
	assert_eq(notice.card_title.text, "Update to join")
	assert_not_null(notice.button("update"))
