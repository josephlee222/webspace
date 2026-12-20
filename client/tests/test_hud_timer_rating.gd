extends GutTest
## 0.4.0 M20.25: HUD chips with conditions (`if`) and timer chips, up to six
## declared and three shown; the pane `rating` block and its RatingStars;
## and the haptics around building (a tick per block, a buzz when the room
## refuses a press).


class Source:
	extends RefCounted
	var def: LogicDef
	var vars := {}
	var machines := {}
	var timers := {}
	var me := {}
	var state := {visible = true, data = {}, personal = false}
	var presses: Array = []

	func my_vars() -> Dictionary:
		return me

	func pane_state(_name: String) -> Dictionary:
		return state

	func press_pane(pane: String, button: String, value: String) -> bool:
		presses.append([pane, button, value])
		return true

	func status_note() -> String:
		return ""


const HUD_LOGIC := {
	"format": "webspace-logic/1",
	"hud": [
		{"icon": "coins", "label": "coins", "value": "me.coins"},
		{"icon": "target", "label": "match", "value": "me.match", "if": "me.building"},
		{"icon": "timer", "label": "left", "timer": "round", "if": "!vars.idle"},
		{"icon": "star", "label": "stars", "value": "me.stars"},
		{"icon": "trophy", "label": "wins", "value": "me.wins"},
		{"icon": "users", "label": "here", "value": "vars.here"},
	],
}


func test_six_chips_declared_with_conditions_and_timers() -> void:
	var d := LogicDef.parse(JSON.stringify(HUD_LOGIC))
	assert_eq(d.hud.size(), 6)
	assert_eq(d.hud[1].when, "me.building")
	assert_eq(d.hud[2].timer, "round")
	assert_eq(d.hud[2].value, "")
	var bad := LogicDef.parse(JSON.stringify({"format": "webspace-logic/1", "hud": [
		{"icon": "x", "label": "both", "value": "me.a", "timer": "t"},
		{"icon": "x", "label": "odd if", "value": "me.a", "if": "nope"},
		{"icon": "x", "label": "fine", "value": "me.a"}]}))
	assert_eq(bad.hud.size(), 1, "a chip with value and timer, or a condition that isn't a binding, is skipped")


func test_chips_show_while_their_condition_holds_three_at_most() -> void:
	var src := Source.new()
	src.def = LogicDef.parse(JSON.stringify(HUD_LOGIC))
	src.me = {coins = 50, match = 72, building = false, stars = 14, wins = 2}
	src.vars = {idle = true, here = 6}
	var m := HudStatsModel.new()
	m.source = src
	m.refresh()
	assert_eq(m.stats.map(func(s: Dictionary) -> String: return s.label), ["coins", "stars", "wins"],
		"not building and no round: the first three that hold")
	src.me.building = true
	src.vars.idle = false
	var now := [1_000_000]  # a lambda keeps a copy of a plain local
	m.clock = func() -> int: return now[0]
	src.timers = {round = {running = true, end_ms = now[0] + 65_000}}
	m.refresh()
	assert_eq(m.stats.map(func(s: Dictionary) -> String: return s.label), ["coins", "match", "left"])
	assert_eq(m.stats[2].value, "1:05", "the time left on the timer")
	assert_null(m.stats[2].number, "a time never counts up like a number")
	assert_true(m.ticking())
	now[0] += 5_000
	m.refresh()
	assert_eq(m.stats[2].value, "1:00")
	src.timers.round.running = false
	m.refresh()
	assert_eq(m.stats.map(func(s: Dictionary) -> String: return s.label), ["coins", "match", "stars"],
		"a timer that isn't running hides")


func test_rating_stars() -> void:
	var r := RatingStars.make(5, "Rate this")
	add_child_autofree(r)
	assert_eq(r.stars.size(), 5)
	assert_eq(RatingStars.make(9).stars.size(), RatingStars.MAX_STARS, "3 to 5 stars")
	watch_signals(r)
	r.stars[2].pressed.emit()
	assert_signal_emitted_with_parameters(r, "rated", [3])
	assert_eq(r.value, 3)
	r._hover(5)
	assert_eq(r.hovered, 5, "pointing lights the stars up to it")
	r.set_interactive(false)
	r.press(1)
	assert_eq(r.value, 3, "on the wall, no rating")
	assert_eq(r.stars[0].custom_minimum_size.x, Ui.dp(RatingStars.TARGET_DP), "full touch targets")


const RATING_DOC := {
	"format": "webspace-pane/1",
	"title": "Rate this build",
	"blocks": [{"rating": "vote", "of": 4, "selected": "me.my_vote", "enabled": "!me.voted"}],
}


func test_pane_rating_presses_its_button_with_the_stars() -> void:
	var r := SpacePanes.parse_document(JSON.stringify(RATING_DOC).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	assert_eq(r.problems, PackedStringArray())
	var src := Source.new()
	var m := PaneModel.make("vote", src)
	m.set_document(r.document)
	var view := PaneDocumentView.make(m, true)
	add_child_autofree(view)
	var stars := view.find_children("", "RatingStars", true, false)[0] as RatingStars
	assert_eq(stars.stars.size(), 4)
	assert_eq(stars.value, 0)
	stars.stars[3].pressed.emit()
	assert_eq(src.presses, [["vote", "vote", "4"]], "the stars go to the room as the button's value")
	src.me = {my_vote = 2, voted = true}
	m.refresh()
	m.flush()
	assert_eq(stars.value, 2, "the room's answer fills the stars")
	assert_false(stars.interactive, "enabled false: no more rating")


func test_building_haptics() -> void:
	var was := Vibrator.driver
	var calls: Array = []
	Vibrator.driver = func(ms: int, amplitude: float) -> void: calls.append([ms, amplitude])
	Haptics.enabled = true
	Haptics.history.clear()
	Haptics.tick()
	Haptics.refuse()
	assert_eq(Haptics.history, [Haptics.TICK_MS, Haptics.REFUSE_MS] as Array[int])
	assert_eq(calls.size(), 2, "both go to the platform's motor")
	Haptics.enabled = false
	Haptics.tick()
	assert_eq(calls.size(), 2, "Settings > Vibration off")
	Haptics.enabled = true
	Vibrator.driver = was
	Haptics.history.clear()
