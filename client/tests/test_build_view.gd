extends GutTest
## 0.4.0 M20.21-M20.24: the build view. BuildGestures sorts touches and
## clicks (tap, turn, hold to paint, pinch, a canceled press never places);
## BuildHistory undoes and redoes; the CameraRig orbits a canvas and comes
## back; the BuildModel places, erases, picks, mirrors and paints lines on
## a real canvas and sends them to the room; the BuildScreen takes the
## phone and desktop shapes; Settings > Controls has a Building group.
## 0.4.0 M25.3-M25.4: Keep a copy saves a .vox (read back as the same
## blocks) and adds a cut-down stamp; sends click; confetti finds a spot.

const LOGIC := {
	"format": "webspace-logic/1",
	"palettes": {"warm": ["#c83c28", "#f0c850", "#3e6fa8"]},
	"canvases": {
		"bench": {"at": [2, 0, -3], "size": [8, 6, 8], "voxel": 0.25, "palette": "warm", "prompt": "Build"},
	},
}


class FakeRoom:
	extends RefCounted
	var builds: Array = []

	func stop() -> void:
		pass

	func has_canvases() -> bool:
		return true

	func send_build(canvas: String, edits: PackedByteArray, seq: int) -> bool:
		builds.append([canvas, edits, seq])
		return true

	func send_logic_input(_kind: String, _target: String, _button := "", _value := "", _index := -1) -> bool:
		return true


# --- gestures ---

func test_a_quick_touch_taps_and_a_drag_turns() -> void:
	var g := BuildGestures.new()
	watch_signals(g)
	g.touch(0, Vector2(100, 100), true, 0)
	g.touch(0, Vector2(102, 101), false, 120)
	assert_signal_emitted_with_parameters(g, "tapped", [Vector2(102, 101)])
	g.touch(0, Vector2(100, 100), true, 1000)
	g.drag(0, Vector2(130, 100), 1050)
	g.drag(0, Vector2(140, 100), 1080)
	g.touch(0, Vector2(140, 100), false, 1100)
	assert_signal_emit_count(g, "turned", 2)
	assert_signal_emit_count(g, "tapped", 1, "a drag never places")


func test_holding_still_then_dragging_paints() -> void:
	var g := BuildGestures.new()
	watch_signals(g)
	g.touch(0, Vector2(50, 50), true, 0)
	g.update(BuildGestures.HOLD_MS + 1)
	assert_signal_emitted_with_parameters(g, "paint_started", [Vector2(50, 50)])
	g.drag(0, Vector2(80, 50), BuildGestures.HOLD_MS + 40)
	g.touch(0, Vector2(80, 50), false, BuildGestures.HOLD_MS + 60)
	assert_signal_emitted_with_parameters(g, "painted", [Vector2(80, 50)])
	assert_signal_emitted(g, "paint_ended")
	assert_signal_not_emitted(g, "tapped")


func test_a_second_finger_cancels_and_pinches() -> void:
	var g := BuildGestures.new()
	watch_signals(g)
	g.touch(0, Vector2(100, 100), true, 0)
	g.touch(1, Vector2(200, 100), true, 30)
	g.drag(1, Vector2(260, 100), 60)
	g.drag(0, Vector2(80, 100), 70)
	g.touch(1, Vector2(260, 100), false, 100)
	g.touch(0, Vector2(80, 100), false, 120)
	assert_signal_not_emitted(g, "tapped", "the first finger's press was canceled")
	assert_signal_emitted(g, "zoomed")
	assert_gt(float(get_signal_parameters(g, "zoomed")[0]), 0.0, "fingers apart zoom in")
	assert_signal_emitted(g, "panned")
	g.touch(0, Vector2(10, 10), true, 500)
	g.cancel()
	assert_eq(g.state, BuildGestures.State.IDLE, "the system took the touch: nothing pending")


func test_the_mouse_clicks_to_place_and_drags_to_paint() -> void:
	var g := BuildGestures.new()
	watch_signals(g)
	g.mouse_left(Vector2(10, 10), true, 0)
	g.mouse_left(Vector2(10, 10), false, 2000)
	assert_signal_emitted(g, "tapped", "a slow click still places (no hold on a mouse)")
	g.mouse_left(Vector2(10, 10), true, 3000)
	g.mouse_drag(Vector2(40, 10), 3010)
	g.mouse_left(Vector2(40, 10), false, 3020)
	assert_signal_emitted_with_parameters(g, "paint_started", [Vector2(10, 10)])
	assert_signal_emitted(g, "paint_ended")
	g.mouse_middle(Vector2(5, 0), false)
	g.mouse_middle(Vector2(5, 0), true)
	assert_signal_emit_count(g, "turned", 1)
	assert_signal_emit_count(g, "panned", 1)


# --- history ---

func test_history_undoes_redoes_and_keeps_a_line_as_one_step() -> void:
	var h := BuildHistory.new()
	var a: Array[Vector3i] = [Vector3i(0, 0, 0)]
	h.record(a, PackedByteArray([0]), PackedByteArray([2]))
	h.begin_line()
	var b: Array[Vector3i] = [Vector3i(1, 0, 0)]
	var c: Array[Vector3i] = [Vector3i(2, 0, 0), Vector3i(1, 0, 0)]
	h.record(b, PackedByteArray([0]), PackedByteArray([3]))
	h.record(c, PackedByteArray([0, 3]), PackedByteArray([3, 1]))
	h.end_line()
	assert_eq(h.steps.size(), 2, "the line is one step")
	var u := h.undo()
	assert_eq(u.cells, [Vector3i(1, 0, 0), Vector3i(2, 0, 0)] as Array[Vector3i])
	assert_eq(u.colours, PackedByteArray([0, 0]), "back to what was there before the line")
	assert_eq(h.redo().colours, PackedByteArray([1, 3]), "painted over: the last colour")
	h.undo()
	h.record(a, PackedByteArray([2]), PackedByteArray([1]))
	assert_false(h.can_redo(), "a new edit drops what was undone")
	for i in BuildHistory.MAX_STEPS + 5:
		h.record(a, PackedByteArray([0]), PackedByteArray([1]))
	assert_eq(h.steps.size(), BuildHistory.MAX_STEPS)


# --- camera ---

func test_the_camera_orbits_a_canvas_and_comes_back() -> void:
	var body := Node3D.new()
	add_child_autofree(body)
	var rig := CameraRig.new()
	body.add_child(rig)
	rig.yaw = 0.4
	rig.distance = 3.5
	rig.orbit(Vector3(3, 0.75, -2), 1.6)
	assert_eq(rig.mode, CameraRig.Mode.ORBIT)
	assert_almost_eq(rig.distance, rig.frame_distance(1.6), 0.001, "frames the canvas")
	assert_eq(rig.arm.collision_mask, 0, "walls don't pull the camera in round a build")
	rig._blend = 1.0
	rig._process(0.0)
	assert_eq(rig.global_position, Vector3(3, 0.75, -2), "turns round the canvas's centre")
	rig.turn(Vector2(0, -10))
	assert_almost_eq(rig.pitch, deg_to_rad(CameraRig.ORBIT_MAX_PITCH), 0.001, "never under the build")
	rig.zoom(-100)
	assert_almost_eq(rig.distance, rig.max_distance, 0.001)
	rig.pan(Vector2(50, 0))
	assert_almost_eq(rig.focus.distance_to(rig.orbit_centre), 1.6, 0.001, "panning stays on the canvas")
	rig.follow_avatar()
	assert_eq(rig.mode, CameraRig.Mode.FOLLOW)
	assert_almost_eq(rig.yaw, 0.4, 0.001, "back as it was")
	assert_almost_eq(rig.distance, 3.5, 0.001)
	assert_eq(rig.arm.collision_mask, PhysicsLayers.CAMERA_MASK)


# --- model on a real canvas ---

func test_tap_places_undo_takes_back_and_mirror_doubles() -> void:
	var s := await _building()
	if s.is_empty():
		return
	var m: BuildModel = s.model
	var room: FakeRoom = s.room
	assert_true(m.input.suspended, "no walking while building")
	m.set_colour(2)
	m.tap(_screen_of(s, Vector3(3.06, 0.0, -1.94)))
	assert_eq(room.builds.size(), 1)
	assert_eq(_decode(room.builds[0][1]), [[_index(4, 0, 4), 2]], "on the floor under the finger, in colour 2")
	assert_true(m.can_undo())
	m.undo()
	assert_eq(_decode(room.builds[1][1]), [[_index(4, 0, 4), 0]], "undo sends what was there")
	m.redo()
	assert_eq(_decode(room.builds[2][1]), [[_index(4, 0, 4), 2]])
	m.toggle_mirror()
	m.tap(_screen_of(s, Vector3(2.31, 0.0, -1.94)))  # cell (1, 0, 4)
	var placed := _decode(room.builds[3][1])
	assert_eq(placed.size(), 2, "mirrored across the width")
	assert_true([_index(1, 0, 4), 2] in placed and [_index(6, 0, 4), 2] in placed)


func test_erase_pick_and_paint_a_line() -> void:
	var s := await _building()
	if s.is_empty():
		return
	var m: BuildModel = s.model
	var room: FakeRoom = s.room
	var v: CanvasView = s.canvases.views.bench
	var cells := PackedByteArray()
	cells.resize(8 * 6 * 8)
	cells[_index(4, 0, 4)] = 3
	s.logic.handle({type = "logic", canvases = {bench = {rev = 2, size = Vector3i(8, 6, 8), cells = cells, can_build = true}}})
	assert_eq(v.canvas.get_cell(Vector3i(4, 0, 4)), 3)
	var top := _screen_of(s, Vector3(3.06, 0.25, -1.94))
	m.set_tool(BuildModel.Tool.PICK)
	m.tap(top)
	assert_eq(m.colour, 3, "picked the block's colour")
	assert_eq(m.tool, BuildModel.Tool.PLACE, "and goes on placing with it")
	m.set_tool(BuildModel.Tool.ERASE)
	m.tap(top)
	assert_eq(_decode(room.builds.back()[1]), [[_index(4, 0, 4), 0]])
	m.set_tool(BuildModel.Tool.PLACE)
	var sent := room.builds.size()
	m.begin_line(_screen_of(s, Vector3(2.56, 0.0, -2.69)))  # cell (2, 0, 1)
	m.line_to(_screen_of(s, Vector3(3.56, 0.0, -2.69)))  # to cell (6, 0, 1)
	m.end_line()
	var line: Array = []
	for b in room.builds.slice(sent):
		line.append_array(_decode(b[1]))
	assert_eq(line.size(), 5, "every cell from 2 to 6, no gaps")
	m.undo()
	assert_eq(_decode(room.builds.back()[1]).size(), 5, "the whole line is one undo")


func test_leaving_and_losing_the_canvas() -> void:
	var s := await _building()
	if s.is_empty():
		return
	var m: BuildModel = s.model
	watch_signals(m)
	s.logic.handle({type = "logic", canvases = {bench = {rev = 3, size = Vector3i(8, 6, 8), can_build = false}}})
	assert_signal_emitted(m, "ended", "the room took the canvas away: the view leaves")
	m.close()
	assert_false(m.input.suspended)
	assert_eq(m.rig.mode, CameraRig.Mode.FOLLOW)
	assert_false(m.open("nope"), "no canvas, no build view")


func test_keep_a_copy_saves_a_vox_and_adds_a_stamp() -> void:
	var s := await _building()
	if s.is_empty():
		return
	var m: BuildModel = s.model
	var v: CanvasView = s.canvases.views.bench
	watch_signals(m)
	m.add_to_stamps()
	assert_signal_emitted_with_parameters(m, "note", ["Place some blocks first"])
	var cells := PackedByteArray()
	cells.resize(8 * 6 * 8)
	cells[_index(2, 0, 3)] = 1
	cells[_index(4, 2, 5)] = 3
	s.logic.handle({type = "logic", canvases = {bench = {rev = 2, size = Vector3i(8, 6, 8), cells = cells, can_build = true}}})
	var got := {}  # filled in by the saver (a lambda can't assign a local)
	m.saver = func(name: String, bytes: PackedByteArray) -> Dictionary:
		got.name = name
		got.bytes = bytes
		return {ok = true, cancelled = false, path = "/tmp/" + name}
	await m.save_vox()
	assert_eq(got.get("name"), "build.vox", "named after the canvas's title")
	var back := WebspaceCanvas.read_blueprint(got.get("bytes", PackedByteArray()))
	assert_true(back.ok, String(back.get("error", "")))
	assert_eq(back.size, Vector3i(3, 3, 3), "the file holds the blocks' box")
	assert_signal_emitted_with_parameters(m, "note", ["Saved build.vox"])
	var was_dir := CreatorStamps.user_dir
	CreatorStamps.user_dir = "user://test-build-keep"
	m.stamps = CreatorStamps.new()
	m.add_to_stamps()
	var mine := m.stamps.find(CreatorStamps.MINE)
	assert_eq(mine.size(), 1)
	if mine.size() == 1:
		var st := m.stamps.stamp(mine[0].name)
		assert_eq(st.size, Vector3i(3, 3, 3), "cut to the blocks")
		assert_eq(st.voxel, 0.25)
		assert_eq(st.cells[0], 1, "the low corner block")
		assert_eq(st.cells[st.cells.size() - 1], 3, "the high corner block")
		assert_eq(st.palette[2], v.def.palette[2])
		m.stamps.remove_saved(mine[0].name)
	CreatorStamps.user_dir = was_dir


func test_keep_names_and_crops() -> void:
	assert_eq(BuildKeep.file_name("Bench 3"), "bench-3.vox")
	assert_eq(BuildKeep.file_name("  Ada's -- Castle! "), "adas-castle.vox")
	assert_eq(BuildKeep.file_name("城"), "build.vox", "no letters a file system takes everywhere")
	var cells := PackedByteArray()
	cells.resize(4 * 4 * 4)
	assert_eq(BuildKeep.crop(cells, Vector3i(4, 4, 4)).size, Vector3i.ZERO, "empty")
	cells[1 + 4 * (2 + 4 * 3)] = 9
	var cut := BuildKeep.crop(cells, Vector3i(4, 4, 4))
	assert_eq(cut.size, Vector3i.ONE)
	assert_eq(cut.cells, PackedByteArray([9]))


func test_sends_click_and_confetti_finds_the_canvas() -> void:
	var s := await _building()
	if s.is_empty():
		return
	var m: BuildModel = s.model
	watch_signals(m)
	m.tap(_screen_of(s, Vector3(3.06, 0.0, -1.94)))
	assert_signal_emitted_with_parameters(m, "sent", [false])
	m.undo()
	assert_signal_emitted_with_parameters(m, "sent", [true])  # taking a block off
	var sounds := BuildSounds.new()
	add_child_autofree(sounds)
	assert_gt(BuildSounds.stream(BuildSounds.Kind.PLACE).data.size(), 1000)
	assert_true(sounds.play(BuildSounds.Kind.PLACE))
	assert_false(sounds.play(BuildSounds.Kind.ERASE), "not twice within MIN_GAP_S")
	var canvases: SpaceCanvases = s.canvases
	var spot := canvases.burst_spot("bench", Vector3(50, 0, 50), 8.0)
	assert_almost_eq((spot.at as Vector3).y, 6 * 0.25 + 0.25, 0.001, "a block over the canvas's top")
	assert_eq((spot.colours as PackedColorArray).size(), 3)
	assert_eq(canvases.burst_spot("", Vector3(3, 0, -2), 8.0).voxel, 0.25, "the visitor's canvas nearby")
	assert_true(canvases.burst_spot("", Vector3(50, 0, 50), 8.0).is_empty(), "none near")
	var c := VoxelConfetti.burst(s.logic.canvases.root, spot.at, spot.colours, spot.voxel)
	assert_true(c.emitting)
	assert_eq(c.amount, VoxelConfetti.AMOUNT)
	assert_true(c.one_shot)


# --- screen ---

func test_the_screen_takes_the_phone_and_desktop_shapes() -> void:
	var was := AppState.compact
	var was_mode := InputMode.current
	for case: Array in [[Vector2i(844, 390), true, BuildScreen.Shape.PHONE_SIDE, [true, 1], 10],
			[Vector2i(390, 844), true, BuildScreen.Shape.PHONE_UP, [false, 1], 7],
			[Vector2i(1280, 720), false, BuildScreen.Shape.DESKTOP, [true, 1], 10]]:
		AppState.compact = case[1]
		InputMode.current = InputMode.Kind.MOUSE if not case[1] else InputMode.Kind.TOUCH
		var vp := SubViewport.new()
		vp.size = case[0]
		vp.disable_3d = true
		add_child_autofree(vp)
		var screen := BuildScreen.new()
		var model := BuildModel.new()
		model.palette = PackedColorArray([Color.RED, Color.GREEN, Color.BLUE, Color.WHITE, Color.BLACK, Color.GRAY,
			Color.YELLOW, Color.CYAN, Color.MAGENTA, Color.ORANGE, Color.PINK, Color.BROWN])
		screen.model = model
		vp.add_child(screen)
		screen.refresh()
		screen._layout()
		assert_eq(screen.shape, case[2])
		assert_eq([screen.tools.vertical, screen.tools.across], case[3], "a column (and how wide) or a row")
		assert_eq(screen.palette.visible_indexes().size(), case[4])
		assert_true(screen.palette.more.visible, "12 colours: the rest behind More")
		assert_eq(screen.keys.visible, not case[1], "the keys card on desktops with a mouse")
		assert_eq(screen.hint.visible, case[1], "the touch hint on phones")
		var r := Rect2(Vector2.ZERO, Vector2(case[0]))
		for part: Control in [screen.tools, screen.palette, screen.top_row]:
			assert_true(r.encloses(part.get_rect()), "%s on screen at %s: %s" % [part.name, case[0], part.get_rect()])
	AppState.compact = was
	InputMode.current = was_mode


func test_palette_bar_keeps_the_colour_in_use_in_view() -> void:
	var bar := PaletteBar.make(7, 34.0)
	add_child_autofree(bar)
	var c := PackedColorArray()
	for i in 12:
		c.append(Color(i / 12.0, 0.5, 0.5))
	bar.set_colours(c)
	bar.set_selected(10)
	assert_eq(bar.visible_indexes(), PackedInt32Array([1, 2, 3, 4, 5, 6, 10]))
	watch_signals(bar)
	(bar.row.get_child(6) as ColourSwatch).pressed.emit()
	assert_signal_emitted_with_parameters(bar, "picked", [10])


func test_settings_lists_a_building_group() -> void:
	InputActions.ensure_registered()
	var list := RemapList.new(OS.get_cache_dir().path_join("webspace-gut-remap-%d.cfg" % Time.get_ticks_usec()))
	add_child_autofree(list)
	assert_not_null(list.find_child("Building", false, false), "a Building heading")
	assert_not_null(list.button(InputActions.BUILD_UNDO, InputRemap.Slot.KEYS))
	assert_eq(InputRemap.group_of(InputActions.BUILD_PLACE), InputRemap.BUILDING)
	var pad_a := InputRemap.binding(InputActions.BUILD_PLACE, InputRemap.Slot.PAD)
	assert_eq(RemapList._used_elsewhere(InputActions.BUILD_PLACE, pad_a), &"",
		"A jumps when walking and places when building: no clash across groups")


func test_key_names_show_modifiers_and_characters() -> void:
	InputActions.ensure_registered()
	var undo := InputRemap.binding(InputActions.BUILD_UNDO, InputRemap.Slot.KEYS)
	var ctrl := "Cmd" if OS.has_feature("macos") else "Ctrl"
	assert_eq(InputRemap.describe(undo), ctrl + "+Z")
	var prev := InputRemap.binding(InputActions.BUILD_COLOUR_PREV, InputRemap.Slot.KEYS)
	assert_eq(InputRemap.describe(prev), "[")
	var shift := InputEventKey.new()
	shift.physical_keycode = KEY_SHIFT
	shift.shift_pressed = true
	shift.pressed = true
	assert_eq(InputRemap.describe(InputRemap._clean(shift)), "Shift", "no Shift+Shift")
	var redo := InputEventKey.new()
	redo.physical_keycode = KEY_Y
	redo.ctrl_pressed = not OS.has_feature("macos")
	redo.meta_pressed = OS.has_feature("macos")
	redo.pressed = true
	var kept := InputRemap._clean(redo)
	assert_eq(InputRemap.describe(kept), ctrl + "+Y", "a rebind keeps the modifier")
	assert_true(kept.is_match(undo.duplicate(), false) == false)


# --- helpers ---

func _building() -> Dictionary:
	if not ClassDB.class_exists(&"WebspaceCanvas"):
		pending("needs the native library")
		return {}
	var root := Node3D.new()
	add_child_autofree(root)
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	logic.scene.add_root(root)
	logic.canvases.root = root
	logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	var presence := PresenceSync.new()
	add_child_autofree(presence)
	var room := FakeRoom.new()
	presence.room = room
	presence.state = "joined"
	presence.people.your_id = 5
	logic.presence = presence
	logic.canvases.presence = presence
	logic.live = true
	logic.canvases.open_build = func(_n: String) -> void: pass
	var empty := PackedByteArray()
	empty.resize(8 * 6 * 8)
	logic.handle({type = "logic", full = true, canvases = {bench = {rev = 1, size = Vector3i(8, 6, 8), cells = empty,
		can_build = true}}})
	var body := Node3D.new()
	add_child_autofree(body)
	var rig := CameraRig.new()
	body.add_child(rig)
	var input := MoveInput.new()
	add_child_autofree(input)
	var m := BuildModel.new()
	m.attach(logic.canvases, rig, input)
	assert_true(m.open("bench"))
	# Straight down onto the bench, close enough that a cell is many pixels.
	rig.pitch = deg_to_rad(CameraRig.ORBIT_MIN_PITCH)
	rig.distance = rig.min_distance
	rig._blend = 1.0
	rig._process(0.0)
	await wait_physics_frames(1)
	return {model = m, room = room, logic = logic, canvases = logic.canvases, rig = rig}


func _screen_of(s: Dictionary, world: Vector3) -> Vector2:
	return (s.rig as CameraRig).camera.unproject_position(world)


static func _index(x: int, y: int, z: int) -> int:
	return x + 8 * (z + 8 * y)


static func _decode(edits: PackedByteArray) -> Array:
	var out := []
	for i in range(0, edits.size(), 3):
		out.append([edits[i] | (edits[i + 1] << 8), edits[i + 2]])
	return out
