extends GutTest
## Router, Screen and ScreenModel (UI structure plan, S1). The Back order is
## one table: what is open, and what one Back leaves open.

var host: Control
var fallbacks := 0


func before_each() -> void:
	host = Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	Router.reset()
	Router.mount(host)
	Router.register(&"drill", {screen = DrillScreen, layer = &"PAGE"})
	fallbacks = 0
	Router.fallback_back = _fallback


func after_each() -> void:
	Router.reset()
	Router.unregister(&"drill")


func _fallback() -> void:
	fallbacks += 1


## Each case: open these (in order), press Back once, then expect these
## routes open, the menu's Resume or not, and the fallback or not. "dialog"
## is History's clear-all question; "drill2" is a screen two levels deep.
## Layers decide first (UiStack: sheet < page < dialog < menu), then the
## one opened last.
const BACK_ORDER := [
	{open = [], left = [], fallback = 1},
	{open = ["history"], left = [], fallback = 0},
	{open = ["history", "dialog"], left = ["history"], fallback = 0},
	{open = ["history", "menu"], left = ["history"], fallback = 0, resume = true},
	{open = ["menu", "history"], left = ["history"], fallback = 0, resume = true},
	{open = ["drill2"], left = ["drill"], fallback = 0},
	{open = ["drill"], left = [], fallback = 0},
	{open = ["history", "drill"], left = ["history"], fallback = 0},
	{open = ["drill", "history"], left = ["history"], fallback = 0},  # pages sit above sheets
	{open = ["drill2", "menu"], left = ["drill"], fallback = 0, resume = true},
]


func test_back_order() -> void:
	for case: Dictionary in BACK_ORDER:
		Router.reset()
		Router.mount(host)
		Router.fallback_back = _fallback
		fallbacks = 0
		var commands: Array[StringName] = []
		(Router.model(&"menu") as MenuModel).command.connect(func(id: StringName) -> void: commands.append(id))
		for what: String in case.open:
			match what:
				"dialog":
					(Router.screen(&"history") as HistoryScreen).confirm_clear()
				"drill2":
					Router.open(&"drill")
					(Router.screen(&"drill") as DrillScreen).level = 2
				_:
					Router.open(StringName(what))
		await wait_process_frames(1)
		assert_true(Router.back(), "%s: Back is always taken" % [case.open])
		var left := Router.open_routes().map(func(id: StringName) -> String: return String(id))
		assert_eq(left, case.left, "%s: left open" % [case.open])
		assert_eq(fallbacks, case.fallback, "%s: fallback" % [case.open])
		assert_eq(&"resume" in commands, case.get("resume", false), "%s: the menu resumes" % [case.open])
		var h := Router.screen(&"history") as HistoryScreen
		if is_instance_valid(h.dialog):
			h.dialog.queue_free()
		for id in Router.open_routes():
			Router.close(id)


func test_screens_are_made_once_and_trimmed_when_closed() -> void:
	var model := Router.model(&"history")
	assert_null(host.find_child("HistoryScreen", false, false), "models first, screens on open")
	var s := Router.open(&"history")
	assert_eq(s.model, model, "the screen gets the router's model")
	assert_eq(Router.open(&"history"), s, "opening again reuses it")
	assert_eq(Router.top(), &"history")
	assert_eq(Router.trim(), 0, "an open screen stays")
	Router.close(&"history")
	assert_false(Router.is_open(&"history"))
	assert_false(s.is_open(), "closed at once, even while it slides out")
	Motion.finish_now((s as HistoryScreen).sheet)
	await wait_process_frames(1)
	assert_eq(Router.trim(), 1, "a closed screen's view is freed")
	assert_eq(Router.model(&"history"), model, "its model stays")
	assert_ne(Router.screen(&"history"), s, "and the view is made again")


func test_sheet_closing_itself_closes_the_route() -> void:
	var s := Router.open(&"history") as HistoryScreen
	s.sheet.close()
	assert_false(Router.is_open(&"history"), "the sheet's × closes the route")
	s.open()
	assert_true(Router.is_open(&"history"), "Screen.open() goes through the router")


func test_model_changes_coalesce() -> void:
	var m := ScreenModel.new()
	var count := [0]
	m.changed.connect(func() -> void: count[0] += 1)
	for i in 5:
		m.notify_changed()
	assert_eq(count[0], 0, "not yet")
	await wait_process_frames(1)
	assert_eq(count[0], 1, "one change per frame")
	m.notify_changed()
	m.flush()
	assert_eq(count[0], 2, "flush sends it now")


func test_menu_hides_controls_when_narrow() -> void:
	var menu := Router.open(&"menu", {in_space = false}) as MenuScreen
	await wait_process_frames(2)
	assert_true(menu.controls_column.visible, "beside the items at 1280 dp")
	assert_false(menu.button(&"home").visible, "space items hidden outside a space")
	host.size = Vector2(700, 720)
	await wait_process_frames(2)
	assert_false(menu.controls_column.visible, "items alone under 840 dp")
	host.size = Vector2(400, 720)
	await wait_process_frames(2)
	var card := menu.find_child("Card", true, false) as Control
	assert_lte(card.get_global_rect().end.x, host.get_global_rect().end.x + 1.0, "fits a 400 dp window")


func test_size_classes() -> void:
	assert_eq(Ui.size_class_for(Vector2(390, 844)), UiTokens.SizeClass.COMPACT, "phone portrait")
	assert_eq(Ui.size_class_for(Vector2(844, 390)), UiTokens.SizeClass.COMPACT, "phone landscape")
	assert_eq(Ui.size_class_for(Vector2(768, 1024)), UiTokens.SizeClass.MEDIUM, "tablet portrait")
	assert_eq(Ui.size_class_for(Vector2(1280, 720)), UiTokens.SizeClass.EXPANDED, "laptop")


func test_list_view_keeps_rows_by_key() -> void:
	var list := ListView.new()
	add_child_autofree(list)
	var built := [0]
	list.key = &"id"
	list.row_builder = func(item: Dictionary) -> Control:
		built[0] += 1
		return Text.body(item.text)
	var items := []
	for i in 100:
		items.append({id = i, text = "Row %d" % i})
	list.set_items(items)
	assert_eq(built[0], ListView.PAGE, "one page")
	var row5 := list.row_for(5)
	items = items.duplicate(true)
	items[7].text = "Changed"
	items.remove_at(3)
	built[0] = 0
	list.set_items(items)
	assert_eq(built[0], 2, "the changed row, and one more to fill the page")
	assert_eq(list.row_for(5), row5, "unchanged rows are kept")
	assert_eq(row5.get_index(), 4, "and moved up")


## Back goes up a level before it closes the screen.
class DrillScreen:
	extends Screen
	var level := 1

	func enter(_args: Dictionary) -> void:
		level = 1

	func back() -> bool:
		if level > 1:
			level -= 1
			return true
		return false
