extends GutTest
## Who somebody is in a browser: the first visit's question over a space, the
## room waiting for the answer, becoming the person from the app and leaving
## again, against a real wsd (WSD_BIN); what the app shows there; and the app's
## side of a code.

const WsdProcess := preload("res://tests/helpers/wsd_process.gd")
const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")

var _wsd := WsdProcess.new()
var _running := false
var _dir := ""


func before_all() -> void:
	_running = _wsd.start({
		"room/scene.glb": GlbBuilder.space({"lobby": [0, 0, 0]}, []),
		"room/space.json": JSON.stringify({format = "webspace/1", title = "Room", scene = {url = "scene.glb"}, spawn = "lobby"}),
	})


func after_all() -> void:
	_wsd.stop()


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-visit-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)


func after_each() -> void:
	WebPage.page_origin = ""
	Handover.fake = Callable()
	WsdProcess._remove_dir(_dir)


func _origin() -> String:
	return "http://127.0.0.1:%d" % _wsd.port


## The app as this server's page, on its room.
func _page(size := Vector2i(1280, 800)) -> Node:
	WebPage.page_origin = _origin()
	var main := await AppHost.start(self, _dir.path_join("settings.cfg"), PackedStringArray(["--url=" + _origin() + "/room"]), size)
	_own_identity(main)
	await wait_until(func() -> bool: return main.runtime.state == SpaceRuntime.State.READY, 10.0)
	return main


func _own_identity(main: Node) -> void:
	main.presence.identity = IdentityStore.new(_dir.path_join("identity.cfg"))
	Services.provide(Services.IDENTITY, main.presence.identity)


func _joined(main: Node) -> bool:
	return await wait_until(func() -> bool: return main.presence.state == "joined", 6.0)


func test_a_first_visit_asks_and_then_joins() -> void:
	if not _running:
		pending("WSD_BIN is not set")
		return
	var main := await _page()
	var card := Router.screen(&"visit") as VisitScreen
	assert_true(Router.is_open(&"visit"))
	assert_null(main.presence.room, "nobody joins before saying who they are")
	Router.back()
	assert_true(Router.is_open(&"visit"), "it can only be answered")
	card.who.name_field.text = "Sam"
	card.who.avatars.choose(&"cy")
	card.go_in()
	assert_true(await _joined(main))
	assert_eq(main.presence.display_name, "Sam")
	assert_eq(UserSettings.get_value(UserSettings.AVATAR, main.settings_path), "cy")
	assert_false(Newcomer.pending())


func test_the_apps_person_then_leaving() -> void:
	if not _running:
		pending("WSD_BIN is not set")
		return
	var main := await _page()
	var store: IdentityStore = main.presence.identity
	var h: Handover = main.nav.visit.handover
	assert_true(await wait_until(func() -> bool: return h.link != "", 5.0), "a code is shown")
	var key := PackedByteArray()
	key.resize(32)
	key.fill(7)
	h.received.emit({seed = key, name = "Ada", avatar = "dee"})
	assert_true(await _joined(main))
	assert_eq(store.seed_for(_origin()), key)
	assert_true(store.is_adopted(_origin()))
	assert_eq(main.presence.display_name, "Ada")
	assert_false(Router.is_open(&"visit"))

	main.show_settings("identity")
	var card: IdentityCard = main.settings.identity_card
	assert_false(card.app_button.visible, "it is the app's person already")
	assert_false(card.backup_button.visible)
	card.confirm_leave().choose(&"ok")
	assert_true(Router.is_open(&"visit"), "it asks again")
	assert_null(main.presence.room)
	assert_ne(store.seed_for(_origin()), key)
	assert_false(store.is_adopted(_origin()))
	assert_eq(main.presence.display_name, "Guest")
	(Router.screen(&"visit") as VisitScreen).go_in()
	assert_true(await _joined(main), "a new person")


func test_a_browser_keeps_its_own_controls() -> void:
	if not _running:
		pending("WSD_BIN is not set")
		return
	var main := await _page()
	(Router.screen(&"visit") as VisitScreen).go_in()
	var bar: SpaceToolbar = main.shell.bar
	assert_true(bar.pill.visible and bar.menu_button.visible)
	for c: Control in [bar.address, bar.back_button, bar.reload_button, bar.home_button, bar.star_button, main.tab_strip]:
		assert_false(c.visible, String(c.name))
	assert_eq(main.hud.toolbar_rect(), Rect2(), "nothing across the top")
	var menu := MenuModel.new()
	menu.has_keys = true
	assert_eq(menu.items().map(func(i: Dictionary) -> StringName: return i.id),
		[&"space_info", &"share", &"copy_link", &"people", &"settings", &"shortcuts"])
	assert_false(Commands.available(&"new_tab"))
	assert_true(Commands.available(&"copy_link"))
	assert_false("When the app opens" in SettingsScreen.SECTIONS)
	assert_false(ErrorCatalog.offers("edit_address"))


func test_the_app_asks_before_it_hands_over() -> void:
	var main := await AppHost.start(self, _dir.path_join("settings.cfg"), PackedStringArray(["--no-start-args"]))
	_own_identity(main)
	var sent := []
	Handover.fake = func(method: int, url: String, _body: String, _word: String) -> Dictionary:
		sent.append([method, url])
		return PeopleApi.answer(204, "")
	var link := "webspace://a.example/_link/" + "A".repeat(22) + Handover.to_url64(_bytes(32))
	main.nav.open_address(link)
	assert_eq(sent, [], "not before the answer")
	main.nav.visit.dialog.choose(Dialog.CANCEL)
	assert_eq(sent, [])
	main.nav.open_address(link)
	main.nav.visit.dialog.choose(&"agree")
	assert_eq(sent, [[HTTPClient.METHOD_PUT, "https://a.example/api/handover/" + "A".repeat(22)]])

	main.presence.identity.separate = false
	main.nav.open_address(link)
	assert_eq(main.nav.visit.dialog.action(&"agree"), null, "one key for every server stays here")
	main.nav.visit.dialog.choose(Dialog.CANCEL)
	assert_eq(sent.size(), 1)
	assert_false(main.nav.visit.open_link("webspace://a.example/plaza"))


func _bytes(n: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(n)
	b.fill(1)
	return b
