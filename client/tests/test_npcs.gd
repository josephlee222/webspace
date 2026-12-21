extends GutTest
## v0.3 M17-B: NPCs in the app. logic.json's NPCs stand where it puts them,
## walk the room's routes on the room clock (every visitor sees them in
## the same place), say lines in a bubble and the chat once, hide far away,
## can be talked to through Interact, and head dialogue panes.

const LOGIC := {
	"format": "webspace-logic/1",
	"interactables": {"bell": {"at": [8, 1, 0], "range": 2, "prompt": "Ring"}},
	"npcs": {
		"greeter": {"at": [0, 0, 2], "yaw": 90, "name": "Mabel", "avatar": "builtin:cy",
			"prompt": "Talk", "range": 3, "look_at_players": true},
		"hen": {"at": [5, 0, 5], "model": "models/hen.glb", "visible": false},
	},
	"panes": {"chat": {"document": "panes/chat.json", "style": "dialogue", "npc": "greeter"}},
}

var _t := 1000.0


func _clock() -> float:
	return _t


func test_logic_file_reads_npcs_and_dialogue_panes() -> void:
	var d := LogicDef.parse(JSON.stringify(LOGIC))
	assert_eq(d.problems.size(), 0, str(d.problems))
	var g: Dictionary = d.npcs.greeter
	assert_eq(g.title, "Mabel")
	assert_eq(g.at, Vector3(0, 0, 2))
	assert_eq(g.yaw, 90.0)
	assert_eq(g.speed, Contract.DEFAULT_NPC_SPEED)
	assert_eq(g.prompt, "Talk")
	assert_true(g.look_at_players)
	assert_eq(d.npcs.hen.title, "", "a creature with no title has no name tag (v0.3 M18-B)")
	assert_false(d.npcs.hen.visible)
	assert_eq(d.panes.chat.style, "dialogue")
	assert_eq(d.panes.chat.npc, "greeter")
	var odd := LogicDef.parse(JSON.stringify({
		"format": "webspace-logic/1",
		"interactables": {"twin": {"at": [0, 0, 0]}},
		"npcs": {"twin": {"at": [1, 0, 0]}, "fast": {"at": [0, 0, 0], "speed": 99}},
		"panes": {"odd": {"document": "panes/x.json", "style": "comic"}},
	}))
	assert_false(odd.npcs.has("twin"), "an NPC can't share an interactable's name")
	assert_eq(odd.npcs.fast.speed, Contract.MAX_NPC_SPEED, "speed is capped")
	assert_eq(odd.panes.odd.style, "", "unknown styles read as plain")
	assert_gt(odd.problems.size(), 0)


# Gate M17: a route played on the room clock lands where the server's walk
# says, at every moment.
func test_route_plays_on_the_room_clock() -> void:
	var route := PackedVector3Array([Vector3(0, 0, -4), Vector3(3, 0, -4)])
	var from := Vector3.ZERO
	assert_eq(NpcRoute.duration(from, route, 2.0), 3.5, "7 m at 2 m/s")
	var p := NpcRoute.at(from, 45.0, route, 2.0, -1.0)
	assert_eq(p.position, from, "before it starts: where it stood")
	p = NpcRoute.at(from, 45.0, route, 2.0, 1.0)
	assert_almost_eq(p.position, Vector3(0, 0, -2), Vector3.ONE * 1e-4)
	assert_almost_eq(p.yaw, 0.0, 1e-4, "facing -Z")
	assert_true(p.walking)
	p = NpcRoute.at(from, 45.0, route, 2.0, 2.5)
	assert_almost_eq(p.position, Vector3(1, 0, -4), Vector3.ONE * 1e-4, "round the corner")
	assert_almost_eq(p.yaw, -90.0, 1e-4, "facing +X")
	p = NpcRoute.at(from, 45.0, route, 2.0, 10.0)
	assert_eq(p.position, Vector3(3, 0, -4), "the walk's end")
	assert_false(p.walking)
	assert_eq(NpcRoute.at(from, 45.0, PackedVector3Array(), 2.0, 5.0), {position = from, yaw = 45.0, walking = false})

	# And the avatar in the space follows it frame by frame.
	var s := _npcs()
	var npcs: SpaceNpcs = s.npcs
	var a: NpcAvatar = npcs.avatars.greeter
	assert_eq(a.position, Vector3(0, 0, 2), "before the room speaks: logic.json's place")
	npcs.apply("greeter", {visible = true, position = Vector3.ZERO, yaw = 0.0, route = route, speed = 2.0,
		route_start_ms = int(_t * 1000.0)})
	_t += 1.0
	npcs._process(1.0 / 60.0)
	assert_almost_eq(a.position, Vector3(0, 0, -2), Vector3.ONE * 1e-3, "one second along the room clock")
	_t += 1.5
	npcs._process(1.0 / 60.0)
	assert_almost_eq(a.position, Vector3(1, 0, -4), Vector3.ONE * 1e-3)
	_t += 30.0
	npcs._process(1.0 / 60.0)
	assert_almost_eq(a.position, Vector3(3, 0, -4), Vector3.ONE * 1e-3, "stands at the end")


func test_lines_show_once_and_fresh_only() -> void:
	var s := _npcs()
	var npcs: SpaceNpcs = s.npcs
	var a: NpcAvatar = npcs.avatars.greeter
	watch_signals(npcs)
	var now_ms := int(_t * 1000.0)
	npcs.apply("greeter", {visible = true, say = "Welcome!", say_start_ms = now_ms})
	assert_signal_emitted_with_parameters(npcs, "said", ["greeter", "Mabel", "Welcome!"])
	assert_gt(a.speech.time_left(), 0.0, "the bubble shows it")
	npcs.apply("greeter", {visible = true, say = "Welcome!", say_start_ms = now_ms})
	assert_signal_emit_count(npcs, "said", 1, "the same line is not said twice")
	npcs.apply("hen", {visible = true, say = "Cluck", say_start_ms = now_ms - 60000})
	assert_signal_emit_count(npcs, "said", 1, "a line from before you came stays quiet")
	assert_eq(SpeechBubble.fit("short"), "short")
	var long := SpeechBubble.fit("word ".repeat(200))
	assert_lt(long.length(), 400, "cut to two lines")
	assert_true(long.ends_with("…"))


func test_visibility_and_distance() -> void:
	var s := _npcs()
	var npcs: SpaceNpcs = s.npcs
	var hen: NpcAvatar = npcs.avatars.hen
	assert_false(hen.visible, "logic.json starts it hidden")
	npcs.apply("hen", {visible = true})
	assert_true(hen.visible, "the room shows it")
	npcs.reset()
	assert_false(hen.visible, "a full state starts again from logic.json")
	var g: NpcAvatar = npcs.avatars.greeter
	var cam := Camera3D.new()
	add_child_autofree(cam)
	cam.make_current()
	cam.global_position = Vector3(0, 1, 2 + NpcAvatar.HIDE_M + 5)
	g.update_lod()
	assert_false(g.visible, "hidden beyond %d m" % NpcAvatar.HIDE_M)
	cam.global_position = Vector3(0, 1, 6)
	g.update_lod()
	assert_true(g.visible, "near again: shown")


func test_talk_through_interact() -> void:
	var s := _npcs()
	var logic: SpaceLogic = s.logic
	var near := logic.in_reach(Vector3(0, 0, 3))
	assert_eq(near, PackedStringArray(["greeter"]), "an NPC with a prompt is in reach")
	assert_eq(logic.prompt("greeter"), "Talk")
	assert_almost_eq(logic.position_of("greeter"), Vector3(0, SpaceNpcs.CHEST_HEIGHT, 2), Vector3.ONE * 1e-3)
	assert_eq(logic.in_reach(Vector3(5, 0, 6)), PackedStringArray(), "no prompt: nothing to say to a hen")
	watch_signals(logic)
	assert_false(logic.interact("greeter"), "no room to hear it")
	assert_signal_emitted_with_parameters(logic, "pressed", ["greeter"])
	assert_false(logic.interact("hen"), "can't talk to it")
	assert_eq(logic.npc_title("greeter"), "Mabel")
	assert_not_null(logic.npc_portrait("greeter"), "a built-in avatar has a portrait already")


func test_npc_lines_in_chat_follow_the_setting() -> void:
	var chat := ChatModel.new()
	var line := chat.add_npc_line("Mabel", "Follow me")
	assert_true(line.npc)
	assert_false(chat.shows_over_world(line), "the bubble is over the world already")
	var view := ChatLine.make(line, false)
	add_child_autofree(view)
	assert_true((view as RichTextLabel).get_parsed_text().contains("Mabel"))
	chat.npc_lines = false
	assert_eq(chat.add_npc_line("Mabel", "Hello"), {}, "Settings > NPC lines in chat off")
	assert_eq(chat.lines.size(), 1)


func test_dialogue_sheet_shows_the_speaker() -> void:
	var s := _npcs()
	var logic: SpaceLogic = s.logic
	var r := SpacePanes.parse_document(JSON.stringify({"format": "webspace-pane/1", "blocks": [
		{"type": "text", "text": "Shall I show you the gallery?"},
		{"type": "button", "id": "yes", "text": "Yes please"},
	]}).to_utf8_buffer())
	if not r.get("ok", false):
		pending("needs the native library")
		return
	var m := PaneModel.make("chat", logic)
	m.set_document(r.document)
	m.refresh()
	assert_eq(m.style, "dialogue")
	assert_eq(m.speaker(), "Mabel")
	var sheet: PaneSheet = add_child_autofree(PaneSheet.new())
	sheet.show_model(m)
	assert_true(sheet.speaker_portrait.visible, "a dialogue shows who speaks")
	assert_true(sheet.speaker_chip.visible)
	assert_eq(sheet.title, "Mabel", "headed by the speaker's name")
	assert_eq(sheet.header.eyebrow, "", "an untitled document: no eyebrow")
	var plain := PaneModel.make("plain", logic)
	plain.set_document(r.document)
	sheet.show_model(plain)
	assert_false(sheet.speaker_portrait.visible, "other panes have no speaker")
	assert_false(sheet.speaker_chip.visible)


class FakeApp:
	extends Node
	var avatar: Node3D
	var mouse_look := MouseLook.new()
	var presence: Object = null


## v0.3.1 M19.10: a conversation closes once you walk away (talk range +
## AppPanes.AWAY_SLACK_M); a small step doesn't, and a pane opened from
## across the room stays.
func test_a_conversation_closes_when_you_walk_away() -> void:
	var s := _npcs()
	var app := FakeApp.new()
	add_child_autofree(app)
	add_child_autofree(app.mouse_look)
	app.avatar = Node3D.new()
	app.add_child(app.avatar)
	app.avatar.position = Vector3(0, 0, 4)
	var ap := AppPanes.new(app)
	add_child_autofree(ap)
	ap.logic = s.logic
	ap.panes = add_child_autofree(SpacePanes.new())
	ap.sheet = add_child_autofree(PaneSheet.new())
	ap.pill = add_child_autofree(RoundButton.new())
	ap.open("chat")
	assert_true(ap.sheet.is_open())
	app.avatar.position = Vector3(0, 0, 6.5)  # 4.5 m: 1.5 past the talk range
	ap._check_away()
	assert_true(ap.sheet.is_open(), "a small step keeps talking")
	app.avatar.position = Vector3(0, 0, 8.5)
	ap._check_away()
	assert_false(ap.sheet.is_open(), "walked away: closed")
	app.avatar.position = Vector3(0, 0, 30)
	ap.open("chat")
	ap._check_away()
	assert_true(ap.sheet.is_open(), "opened from afar: stays")


class PressSpy:
	extends SpaceLogic
	var presses: Array = []

	func press_pane(pane: String, button: String, value := "") -> bool:
		presses.append([pane, button, value])
		return true


## v0.3.1 M19.22: closing a personal pane's sheet tells the room (its
## `close` button), so its rule can hide it and the reopen pill goes too.
## A pane the room hid first hears nothing.
func test_closing_a_personal_pane_sends_close() -> void:
	var spy := PressSpy.new()
	add_child_autofree(spy)
	spy.use(LogicDef.parse(JSON.stringify(LOGIC)))
	spy.live = true
	spy.personal = {"chat": {visible = true, data = {}}}
	var app := FakeApp.new()
	add_child_autofree(app)
	add_child_autofree(app.mouse_look)
	var ap := AppPanes.new(app)
	add_child_autofree(ap)
	ap.logic = spy
	ap.panes = add_child_autofree(SpacePanes.new())
	ap.sheet = add_child_autofree(PaneSheet.new())
	ap.pill = add_child_autofree(RoundButton.new())
	ap.sheet.closed.connect(ap._on_sheet_closed)
	ap.open("chat")
	ap.sheet.close()
	assert_eq(spy.presses, [["chat", "close", ""]], "the visitor closed it: the room hears close")
	spy.personal = {"chat": {visible = false, data = {}}}
	ap.model("chat").refresh()
	ap.open("chat")
	ap.sheet.close()
	assert_eq(spy.presses.size(), 1, "hidden by the room already: nothing more")


func _npcs() -> Dictionary:
	var root := Node3D.new()
	root.name = "Space"
	add_child_autofree(root)
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	logic.scene.add_root(root)
	logic.npcs.root = root
	logic.npcs.clock = _clock
	logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	return {logic = logic, npcs = logic.npcs, root = root}
