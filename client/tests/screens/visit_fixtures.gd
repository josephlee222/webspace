class_name VisitFixtures
extends RefCounted
## Screen catalog states for the app in a browser: "Who is visiting?" over a
## space, with a code, with one nobody used, and on a phone; what is left of the
## toolbar and the menu; Settings > Identity there with the code; and the app
## asking whether to let a browser in. The code is a fixed one: a real one is
## different every time.

const ORIGIN := "https://webspace.cat2.link"
## 22 characters for the code's id and 43 for the browser's key.
const LINK := ORIGIN + "/_link/BxIdKDM-SVRfanWAi5ahrAByxRdpvA5QovVHmew-gNMld8ocbrEDVaf6TJ7hM4XYI"

var f: ScreenFixtures


func _init(fixtures: ScreenFixtures) -> void:
	f = fixtures


static func reset() -> void:
	WebPage.page_origin = ""
	Handover.fake = Callable()
	(Router.model(&"app_code") as AppCodeModel).on_phone = Platform.is_mobile()


## The app as a page of ORIGIN, whose server gives no codes: states set theirs.
func _page(welcomed: bool) -> Node:
	WebPage.page_origin = ORIGIN
	Handover.fake = func(_m: int, _u: String, _b: String, _w: String) -> Dictionary: return PeopleApi.answer(500, "")
	UserSettings.set_value(UserSettings.WELCOMED, welcomed, f.settings_path)
	var main := await f._space()
	var space: SpaceModel = main.shell.space
	space.file = ""
	space.title = "Plaza"
	space.url = ORIGIN + "/plaza"
	space.notify_changed()
	space.flush()
	await f._frames(2)
	return main


func _show_code(main: Node, state: Handover.State) -> void:
	var h: Handover = main.nav.visit.handover
	h.state = state
	h.link = LINK if state == Handover.State.SHOWN else ""
	h.changed.emit()
	await f._frames(6)


func visit() -> Node:
	var main := await _page(false)
	await _show_code(main, Handover.State.SHOWN)
	return main


func visit_code_over() -> Node:
	var main := await _page(false)
	await _show_code(main, Handover.State.OVER)
	return main


## Nobody can scan their own screen: a button opens the app.
func visit_on_phone() -> Node:
	(Router.model(&"app_code") as AppCodeModel).on_phone = true
	return await visit()


func page_hud() -> Node:
	return await _page(true)


func page_menu() -> Node:
	var main := await _page(true)
	main.commands.open_menu()
	await f._frames(6)
	return main


func page_identity() -> Node:
	var main := await _page(true)
	f._fixed_identity(main)
	main.show_settings("identity")
	await f._frames(6)
	return main


func page_app_code() -> Node:
	var main := await page_identity()
	Router.open(&"app_code")
	await _show_code(main, Handover.State.SHOWN)
	return main


## The app, after a scan.
func page_let_in() -> Node:
	f._seed()
	var main := await f._start()
	main.nav.visit.open_link(LINK)
	await f._frames(6)
	return main
