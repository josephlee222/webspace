extends GutTest
## M1.5: AvatarController on the plaza sample.
## Plaza layout (samples/plaza/generate.py): lobby (0,0,24); a colonnade pillar at (20,0,0); 30 degree ramp
## at x=-24 and 50 degree ramp at x=-28, both rising towards -Z from z~5.7
## and z~4.8; stairs of 0.25 m (0.5 m deep) from x=22 up to a 3 m terrace at x=28 (+X).

var _space: Node3D
var _avatar: AvatarController


func before_all() -> void:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.plaza_glb())
	assert_true(r.ok(), r.message)
	_space = r.root
	add_child(_space)


func after_all() -> void:
	if _space:
		_space.free()


func before_each() -> void:
	_avatar = AvatarController.new()
	add_child_autofree(_avatar)


func after_each() -> void:
	for a in [InputActions.MOVE_FORWARD, InputActions.RUN]:
		Input.action_release(a)


func _place(pos: Vector3, yaw: float) -> void:
	_avatar.global_position = pos
	_avatar.camera_rig.yaw = yaw
	_avatar.velocity = Vector3.ZERO
	await _frames(30)  # settle onto the floor (fall + landing state)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _walk(seconds: float, run := false) -> void:
	Input.action_press(InputActions.MOVE_FORWARD)
	if run:
		Input.action_press(InputActions.RUN)
	await _frames(int(seconds * Engine.physics_ticks_per_second))
	Input.action_release(InputActions.MOVE_FORWARD)
	Input.action_release(InputActions.RUN)


func test_builds_capsule_and_camera() -> void:
	var shapes := _avatar.find_children("*", "CollisionShape3D", false, false)
	assert_eq(shapes.size(), 1)
	var cap := (shapes[0] as CollisionShape3D).shape as CapsuleShape3D
	assert_almost_eq(cap.radius, 0.35, 0.001)
	assert_almost_eq(cap.height, 1.75, 0.001)
	assert_not_null(_avatar.camera_rig.camera)
	assert_almost_eq(_avatar.jump_velocity(), sqrt(2.0 * 9.81 * 1.0), 0.05)


func test_scripted_walk_covers_16_m_in_10_s() -> void:
	await _place(Vector3(0, 0.05, 24), 0.0)
	var start := _avatar.global_position
	await _walk(10.0)
	var d := Vector2(_avatar.global_position.x - start.x, _avatar.global_position.z - start.z).length()
	assert_between(d, 15.7, 16.1, "walk is 1.6 m/s")
	assert_lt(_avatar.global_position.z, start.z, "forward is -Z at yaw 0")


func test_run_is_4_5_m_per_s() -> void:
	await _place(Vector3(0, 0.05, 24), 0.0)
	Input.action_press(InputActions.MOVE_FORWARD)
	Input.action_press(InputActions.RUN)
	await _frames(30)  # reach full speed
	var start := _avatar.global_position
	await _frames(Engine.physics_ticks_per_second)  # one second
	assert_between(start.distance_to(_avatar.global_position), 4.4, 4.6, "run speed in m/s")


func test_cannot_climb_a_50_degree_ramp() -> void:
	await _place(Vector3(-28, 0.05, 7.0), 0.0)
	await _walk(4.0)
	assert_lt(_avatar.global_position.y, 0.5, "should slide back, not climb")


func test_climbs_a_30_degree_ramp() -> void:
	await _place(Vector3(-24, 0.05, 7.0), 0.0)
	await _walk(4.0)
	assert_gt(_avatar.global_position.y, 1.9, "should reach the landing at 2 m")


func test_climbs_0_25_m_stairs() -> void:
	await _place(Vector3(21.0, 0.05, 0), -PI / 2)  # facing +X, past the colonnade pillar at x=20
	await _walk(6.0)  # 7 m to the terrace at walking speed, with time to spare
	assert_gt(_avatar.global_position.y, 2.9, "should reach the 3 m terrace")


func test_jump_reaches_about_1_m() -> void:
	await _place(Vector3(0, 0.05, 24), 0.0)
	var ground := _avatar.global_position.y
	_avatar.input.request_jump()
	var top := ground
	for i in 90:
		await get_tree().physics_frame
		top = maxf(top, _avatar.global_position.y)
	assert_between(top - ground, 0.9, 1.1)
	assert_true(_avatar.is_on_floor(), "landed again")


func test_state_follows_movement() -> void:
	await _place(Vector3(0, 0.05, 24), 0.0)
	assert_eq(_avatar.state, AvatarController.State.IDLE)
	Input.action_press(InputActions.MOVE_FORWARD)
	await _frames(10)
	assert_eq(_avatar.state, AvatarController.State.WALK)
	Input.action_press(InputActions.RUN)
	await _frames(20)
	assert_eq(_avatar.state, AvatarController.State.RUN)
