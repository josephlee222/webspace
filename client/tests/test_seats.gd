extends GutTest
## Seats. OMI_seat nodes import as seats (the gallery's benches have four), a
## seat in reach offers Sit on the interact prompt even in a space with no
## logic.json, sitting puts the avatar where the sit clip's hips land on the
## seat and holds it there, and moving stands it up in front of the seat.

const SEAT := {"back": [0, 0, 0.2], "foot": [0, -0.5, -0.3], "knee": [0, 0, -0.2]}


func test_parse_takes_three_points_and_refuses_a_line() -> void:
	var s := OmiSeatExtension.parse(SEAT)
	assert_eq(s.back, Vector3(0, 0, 0.2))
	assert_almost_eq(float(s.angle), PI * 0.5, 0.0001, "90 degrees when left out")
	assert_eq(OmiSeatExtension.parse({"back": [0, 0, 0.2], "knee": [0, 0, -0.2]}), {}, "no foot")
	assert_eq(OmiSeatExtension.parse({"back": [0, 0, 1], "knee": [0, 0, 0], "foot": [0, 0, -1]}), {},
		"three points on one line: no way to sit")
	assert_eq(OmiSeatExtension.parse({"back": [0, 0, "x"], "knee": [0, 0, 0], "foot": [0, -1, 0]}), {})
	assert_eq(OmiSeatExtension.parse({"back": [0, 0, 1e6], "knee": [0, 0, 0], "foot": [0, -1, 0]}), {})
	assert_eq(OmiSeatExtension.parse("seat"), {})


func test_the_pose_faces_from_back_to_knee() -> void:
	# A seat facing +X (yaw -90), its top 0.5 m over the floor.
	var xf := Transform3D(Basis(Vector3.UP, deg_to_rad(-90.0)), Vector3(0, 0.5, 3))
	var p := SpaceSeats.pose(xf, OmiSeatExtension.parse(SEAT))
	var sit: Transform3D = p.sit
	assert_almost_eq(-sit.basis.z, Vector3.RIGHT, Vector3.ONE * 0.001, "faces +X")
	assert_almost_eq(sit.origin, Vector3(-0.2 + SpaceSeats.BACK_TO_ORIGIN_M, 0.5 - Contract.DEFAULT_SEAT_HEIGHT, 3),
		Vector3.ONE * 0.001, "hips over the seat")
	assert_almost_eq(p.stand, Vector3(0.3 + SpaceSeats.STAND_AHEAD_M, 0.1, 3), Vector3.ONE * 0.001,
		"standing up in front of the feet")


func test_the_gallery_benches_are_seats() -> void:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.gallery_glb())
	assert_true(r.ok(), r.message)
	add_child_autofree(r.root)
	var seats := SpaceSeats.new()
	add_child_autofree(seats)
	seats.add(r.root)
	assert_eq(seats.count(), 4, "two benches, a seat facing each wall")
	var near := seats.in_reach(Vector3(0.8, 0, -7.6))
	assert_gt(near.size(), 0)
	assert_eq(near[0].prompt, "Sit")
	var pose := seats.pose_of(near[0].name)
	assert_almost_eq(-(pose.sit as Transform3D).basis.z, Vector3.RIGHT, Vector3.ONE * 0.001, "the east seat looks east")
	assert_eq(seats.in_reach(Vector3(8, 0, 4)), [] as Array[Dictionary], "none by the entrance")
	assert_eq(seats.pose_of("99"), {})
	seats.clear()
	assert_eq(seats.count(), 0)


func test_sitting_holds_and_moving_stands_up() -> void:
	var input := MoveInput.new()
	add_child_autofree(input)
	var avatar := AvatarController.new()
	avatar.input = input
	add_child_autofree(avatar)
	watch_signals(avatar)
	var at := Transform3D(Basis(Vector3.UP, PI), Vector3(2, 0.05, 1))
	avatar.sit(at, Vector3(2, 0.1, 1.6))
	assert_true(avatar.seated)
	assert_signal_emitted(avatar, "teleported", "others see the jump as a teleport, not speeding")
	for i in 5:
		avatar._physics_process(0.1)
	assert_almost_eq(avatar.global_position, Vector3(2, 0.05, 1), Vector3.ONE * 0.001, "no gravity on a seat")
	input.set_touch_move(Vector2(0, -1))
	avatar._physics_process(0.016)
	assert_false(avatar.seated, "moving stands up")
	assert_almost_eq(avatar.global_position, Vector3(2, 0.1, 1.6), Vector3.ONE * 0.05, "in front of the seat")
	input.set_touch_move(Vector2.ZERO)


## Swapping spaces takes the old scene out of the tree and then frees it; a
## streamed chunk does the same alone.
func test_seats_of_a_scene_that_went_are_gone() -> void:
	var seats := SpaceSeats.new()
	add_child_autofree(seats)
	var scenes: Array[Node3D] = []
	for i in 2:
		var bench := Node3D.new()
		bench.set_meta(OmiSeatExtension.META, {back = Vector3(i, 0.5, 0), knee = Vector3(i, 0.5, 0.4), foot = Vector3(i, 0, 0.4), angle = PI / 2})
		add_child(bench)
		seats.add(bench)
		scenes.append(bench)
	assert_eq(seats.in_reach(Vector3.ZERO).size(), 2)
	remove_child(scenes[0])
	assert_eq(seats.in_reach(Vector3.ZERO).size(), 1, "out of the tree")
	scenes[0].free()
	assert_eq(seats.in_reach(Vector3.ZERO).size(), 1)
	var third := Node3D.new()
	add_child_autofree(third)
	seats.add(third)
	assert_eq(seats.count(), 1, "the bench that is still there stays")
	scenes[1].free()


func test_a_seat_offers_sit_without_logic() -> void:
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	var body := Node3D.new()
	add_child_autofree(body)
	var m := InteractModel.new()
	m.attach(logic, body)
	var sat: Array[String] = []
	m.seats = func(_at: Vector3) -> Array[Dictionary]:
		return [{name = "3", at = Vector3(0.5, 0.5, 0), prompt = "Sit"}] as Array[Dictionary]
	m.sit = func(id: String) -> void: sat.append(id)
	m.refresh()
	assert_true(m.active, "a seat is enough to show the prompt")
	assert_eq(m.target, InteractModel.SEAT + "3")
	assert_eq(m.prompt, "Sit")
	assert_eq(m.note, "", "sitting needs no room")
	assert_true(m.press())
	assert_eq(sat, ["3"])
	m.seats = func(_at: Vector3) -> Array[Dictionary]: return [] as Array[Dictionary]
	m.refresh()
	assert_false(m.active, "no logic, no seat: nothing to press")
