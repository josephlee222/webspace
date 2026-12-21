extends GutTest
## v0.2 M10-C: the app's side of space logic. logic.json is read and
## checked, the room's state drives things and lights, effects become
## notices, the Interact prompt and button take real input, and two
## visitors against a real wsd see one press together.

const WsdProcess := preload("res://tests/helpers/wsd_process.gd")
const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")

const LOGIC := {
	"format": "webspace-logic/1",
	"things": {"flow": {"nodes": ["Flow"]}},
	"lights": {"lamps": {"nodes": ["Lamp"], "on": true}},
	"interactables": {"button": {"at": [0, 1, 0], "range": 3, "prompt": "Switch the fountain", "nodes": ["Button"]}},
}

var _store := ""


func before_each() -> void:
	_store = OS.get_cache_dir().path_join("webspace-gut-space-logic-%d" % Time.get_ticks_usec())


func after_each() -> void:
	Snackbar.clear_all()
	WsdProcess._remove_dir(_store)


func test_parse_checks_the_file() -> void:
	var d := LogicDef.parse(JSON.stringify(LOGIC))
	assert_not_null(d)
	assert_eq(d.things.flow.nodes, PackedStringArray(["Flow"]))
	assert_eq(d.interactables.button.prompt, "Switch the fountain")
	assert_eq(d.problems.size(), 0, str(d.problems))
	assert_null(LogicDef.parse("{}"), "not a logic file")
	assert_null(LogicDef.parse("not json"))
	assert_null(LogicDef.parse(" ".repeat(Contract.MAX_LOGIC_FILE_BYTES + 1)), "too big")
	var odd := LogicDef.parse(JSON.stringify({
		"format": "webspace-logic/1",
		"things": {"no spaces": {"nodes": ["A"]}},
		"interactables": {"far": {"at": [0, 0, 0], "range": 50, "prompt": "x".repeat(80)}},
	}))
	assert_false(odd.things.has("no spaces"), "names read the same in rules")
	assert_eq(odd.interactables.far.range, Contract.MAX_INTERACT_RANGE, "range is capped")
	assert_true(odd.interactables.far.prompt.length() <= Contract.MAX_PROMPT_LEN)
	assert_gt(odd.problems.size(), 0, "problems are listed for the debug page")


func test_room_state_drives_things_and_lights() -> void:
	var s := _logic_with_scene()
	var logic: SpaceLogic = s.logic
	var flow: Node3D = s.flow
	var lamp: OmniLight3D = s.lamp
	assert_true(flow.visible)
	logic.handle({"type": "logic", "full": true, "things": {"flow": {"visible": false}}, "lights": {"lamps": {"on": false}}})
	assert_false(flow.visible, "hidden by the room")
	assert_false(lamp.visible, "switched off by the room")
	assert_true(logic.live)
	var now_ms := int(Time.get_unix_time_from_system() * 1000.0)
	logic.handle({"type": "logic", "things": {"flow": {
		"visible": true, "moved": true, "position": Vector3(0, 2, 0), "move_seconds": 0.2, "move_start_ms": now_ms,
	}}})
	assert_true(flow.visible)
	await wait_seconds(0.4)
	assert_almost_eq(flow.global_position, Vector3(4, 2, 0), Vector3.ONE * 0.01, "moved by its offset over time")
	# A full state starts again from logic.json: back where the scene put it.
	logic.handle({"type": "logic", "full": true})
	assert_almost_eq(flow.global_position, Vector3(4, 0, 0), Vector3.ONE * 0.01)
	assert_true(lamp.visible)


func test_effects_become_notices() -> void:
	var logic: SpaceLogic = _logic_with_scene().logic
	watch_signals(logic)
	logic.handle({"type": "logic_effect", "kind": "toast", "text": "Round 2"})
	logic.handle({"type": "logic_effect", "kind": "chat", "text": "Ada turned the fountain off"})
	logic.handle({"type": "logic_effect", "kind": "toast", "text": ""})
	assert_signal_emitted_with_parameters(logic, "toast_requested", ["Round 2"])
	assert_signal_emit_count(logic, "toast_requested", 1, "empty text says nothing")
	assert_signal_emitted_with_parameters(logic, "chat_requested", ["Ada turned the fountain off"])
	assert_eq(logic.events.size(), 3, "the debug page's event list")


func test_a_confetti_sound_asks_for_confetti() -> void:
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	logic.use(LogicDef.parse(JSON.stringify({"format": "webspace-logic/1", "sounds": {
		"done": {"file": "sounds/done.wav", "confetti": true}, "click": {"file": "sounds/click.wav"}}})))
	assert_true(logic.def.sounds.done.confetti)
	assert_false(logic.def.sounds.click.confetti)
	watch_signals(logic)
	logic.handle({"type": "logic_effect", "kind": "sound", "name": "click"})
	assert_signal_not_emitted(logic, "confetti_requested")
	logic.handle({"type": "logic_effect", "kind": "sound", "name": "done"})
	assert_signal_emitted(logic, "confetti_requested")


func test_a_space_cannot_flood_notices() -> void:
	for i in 6:
		Notice.from_source("Plaza", "Message %d" % i)
	var shown := Notice.notices()
	assert_eq(shown.size(), Notice.MAX_NOTICES, "a burst is cut, not queued")
	assert_eq(shown[0].label.text, "Message 5", "newest first")
	assert_eq(shown[1].label.text, "Message 4")
	assert_eq(shown[0].source_label.text, "Plaza", "the space's name is shown above its words")
	assert_null(Snackbar.current(), "the bottom stays free for the app's own messages")
	UiStack.top_clearance = 60.0
	Notice._place_notices()
	assert_gte(shown[0].position.y, 60.0, "under the top bar")
	assert_false(shown[0].behind, "the newest in front")
	assert_true(shown[1].behind, "older ones wait behind it")
	assert_gt(shown[1].get_rect().end.y, shown[0].get_rect().end.y, "an older one's edge peeks out under it")
	assert_lt(shown[1].size.x, shown[0].size.x, "a step narrower")
	UiStack.top_clearance = 0.0


func test_space_chat_lines_are_marked() -> void:
	var chat := ChatModel.new()
	var line := chat.add_space_line("Plaza", "Ada turned the fountain off")
	assert_true(line.space)
	assert_eq(line.who, "Plaza")
	assert_eq(line.key, "", "no person's colour")
	var plain := chat.add_line("Plaza", "hi")
	assert_false(plain.space, "a person named like the space is still a person")


func test_prompt_key_and_button_press() -> void:
	InputActions.ensure_registered()  # the app does this at start
	var s := _logic_with_scene()
	var logic: SpaceLogic = s.logic
	var avatar := Node3D.new()
	add_child_autofree(avatar)
	avatar.global_position = Vector3(0.5, 0, 0)
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child_autofree(layer)
	var hud := InteractHud.new()
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(hud)
	layer.add_child(hud.button)
	hud.model.attach(logic, avatar)
	hud.model.refresh()
	hud.model.flush()
	assert_eq(hud.model.target, "button")
	assert_eq(hud.model.note, "Interactive parts need a connection", "no room: says why")
	assert_true(hud.chip.visible)
	assert_false(hud.button.visible)

	# In a room (held, no server here): the key and the pill both press.
	var presence := PresenceSync.new()
	add_child_autofree(presence)
	logic.presence = presence
	presence.state = "joined"
	logic.live = true
	hud.model.refresh()
	hud.model.flush()
	assert_eq(hud.model.note, "")
	watch_signals(logic)
	var key := InputEventKey.new()
	key.keycode = KEY_E
	key.physical_keycode = KEY_E
	key.pressed = true
	Input.parse_input_event(key)
	Input.flush_buffered_events()
	await wait_process_frames(2)
	key = key.duplicate()
	key.pressed = false
	Input.parse_input_event(key)
	Input.flush_buffered_events()
	assert_signal_emitted(logic, "pressed", "E presses")
	assert_eq(get_signal_parameters(logic, "pressed"), ["button"])

	hud.set_touch_mode(true)
	assert_true(hud.button.visible)
	assert_eq(hud.button.text, "Switch the fountain", "the pill shows the prompt")
	hud.button.position = Vector2(100, 100)
	await wait_process_frames(2)
	var at := hud.button.get_global_transform_with_canvas() * (hud.button.size * 0.5)
	at = get_viewport().get_final_transform() * at
	for down: bool in [true, false]:
		var t := InputEventScreenTouch.new()
		t.position = at
		t.pressed = down
		Input.parse_input_event(t)
		Input.flush_buffered_events()
		await wait_process_frames(2)
	assert_signal_emit_count(logic, "pressed", 2, "a tap on the pill presses")

	avatar.global_position = Vector3(20, 0, 0)
	hud.model.refresh()
	hud.model.flush()
	assert_eq(hud.model.target, "", "out of reach")
	assert_false(hud.button.visible)
	assert_false(hud.chip.visible)


func test_data_table_keeps_the_last_rows() -> void:
	var t := DataTable.make([{"title": "Time", "width_dp": 72.0}, {"title": "Event", "expand": true}])
	add_child_autofree(t)
	var rows := []
	for i in DataTable.MAX_ROWS + 10:
		rows.append(["%d" % i, "event %d" % i])
	t.set_rows(rows)
	assert_eq(t.rows.size(), DataTable.MAX_ROWS)
	assert_eq(t.rows[-1][0], "%d" % (DataTable.MAX_ROWS + 9), "the newest rows stay")
	t.highlight(3)
	assert_eq(t.highlighted, 3)
	await wait_process_frames(1)
	assert_gt(t.get_combined_minimum_size().y, 0.0)


## Two visitors in a room on a real wsd: one press, both see the fountain
## stop and the chat line.
func test_two_visitors_see_one_press() -> void:
	var wsd := WsdProcess.new()
	var rules := {
		"format": "webspace-rules/1",
		"vars": {"flow": true},
		"rules": [{"when": "interact", "target": "button", "do": [
			{"set": "flow", "to": "not flow"},
			{"if": "flow", "then": [{"show": "flow"}], "else": [{"hide": "flow"}]},
			{"chat": "{{player.name}} switched it"},
		]}],
	}
	var started := wsd.start({
		"room/scene.glb": GlbBuilder.space({"lobby": [0, 0, 0]}, []),
		"room/space.json": JSON.stringify({
			"format": "webspace/1", "title": "Room", "scene": {"url": "scene.glb"}, "spawn": "lobby", "logic": "logic.json",
		}),
		"room/logic.json": JSON.stringify(LOGIC),
		"room/logic/rules.json": JSON.stringify(rules),
	})
	if not started:
		pending("set WSD_BIN to run room tests against a real wsd")
		return
	var visitors: Array[Dictionary] = []
	for who: String in ["Ada", "Bo"]:
		var s := _logic_with_scene()
		var avatar := AvatarController.new()
		avatar.process_mode = Node.PROCESS_MODE_DISABLED
		add_child_autofree(avatar)
		avatar.global_position = Vector3(0.5, 0, 0)
		var p := PresenceSync.new()
		p.identity = IdentityStore.new(_store.path_join(who).path_join("seeds.cfg"))
		p.display_name = who
		add_child_autofree(p)
		p.track(avatar)
		var logic: SpaceLogic = s.logic
		logic.presence = p
		p.logic_received.connect(logic.handle)
		var chat: Array[String] = []
		logic.chat_requested.connect(func(text: String) -> void: chat.append(text))
		assert_true(p.join(wsd.manifest("room")))
		visitors.append({"logic": logic, "flow": s.flow, "chat": chat})
	await _until(func() -> bool: return visitors.all(func(v: Dictionary) -> bool:
		return (v.logic as SpaceLogic).status() == SpaceLogic.Status.ON), 10.0)
	var ada: SpaceLogic = visitors[0].logic
	assert_eq(ada.status(), SpaceLogic.Status.ON)
	assert_true(ada.interact("button"), "sent to the room")
	await _until(func() -> bool: return visitors.all(func(v: Dictionary) -> bool:
		return not (v.flow as Node3D).visible and not (v.chat as Array).is_empty()), 10.0)
	for v in visitors:
		assert_false((v.flow as Node3D).visible, "both see the fountain stop")
		assert_eq(v.chat, ["Ada switched it"])
		assert_eq((v.logic as SpaceLogic).vars.get("flow"), false)
	wsd.stop()


## A SpaceLogic over a small scene: Flow (a mesh) at x 4, Lamp, Button.
func _logic_with_scene() -> Dictionary:
	var root := Node3D.new()
	root.name = "Space"
	var flow := Node3D.new()
	flow.name = "Flow"
	flow.position = Vector3(4, 0, 0)
	var mesh := MeshInstance3D.new()
	mesh.mesh = BoxMesh.new()
	flow.add_child(mesh)
	root.add_child(flow)
	var lamp := OmniLight3D.new()
	lamp.name = "Lamp"
	root.add_child(lamp)
	var button := Node3D.new()
	button.name = "Button"
	button.position = Vector3(0, 1, 0)
	root.add_child(button)
	add_child_autofree(root)
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	logic.scene.add_root(root)
	logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	return {"logic": logic, "flow": flow, "lamp": lamp}


func _until(done: Callable, timeout_s: float) -> void:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while not done.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
