extends GutTest
## M1.7: spawn points and respawn after a long fall.

var _space: Node3D
var _info: SpaceInfo


func before_all() -> void:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.plaza_glb())
	assert_true(r.ok(), r.message)
	_space = r.root
	add_child(_space)
	_info = SpaceInfo.from_scene(_space)


func after_all() -> void:
	if _space:
		_space.free()


func test_spawn_points_imported() -> void:
	assert_eq(
		_info.spawn_points.keys(),
		["lobby", "fountain", "gallery_door", "farm_gate", "yard_gate", "city_ring", "picnic_gate"],
		"plaza spawns, in scene order"
	)
	var lobby: Node3D = _info.spawn_points["lobby"]
	assert_eq(lobby.get_meta(OmiSpawnPointExtension.META)["title"], "Lobby")


func test_pick_spawn_order() -> void:
	assert_almost_eq(_info.pick_spawn("fountain", "lobby").origin, Vector3(0, 0, 7.5), Vector3.ONE * 0.01, "#fragment wins")
	assert_almost_eq(_info.pick_spawn("", "fountain").origin, Vector3(0, 0, 7.5), Vector3.ONE * 0.01, "then the manifest")
	assert_almost_eq(_info.pick_spawn("nope", "").origin, Vector3(0, 0, 24), Vector3.ONE * 0.01, "then the first spawn")
	assert_eq(SpaceInfo.new().pick_spawn(), Transform3D.IDENTITY, "then the origin")


func test_lowest_collider_is_the_ground_slab() -> void:
	assert_almost_eq(_info.lowest_collider_y, -0.5, 0.01)


func test_drop_test_returns_to_spawn() -> void:
	var avatar := AvatarController.new()
	add_child_autofree(avatar)
	var respawner := Respawner.new()
	respawner.avatar = avatar
	var spawn := _info.pick_spawn("", "lobby")
	respawner.configure(_info, spawn)
	add_child_autofree(respawner)
	watch_signals(respawner)
	avatar.teleport(Transform3D(Basis.IDENTITY, Vector3(80, 5, 0)))  # off the edge of the world
	# Free fall to 50 m below -0.5 takes about 3.3 s; allow 5.
	for i in 5 * Engine.physics_ticks_per_second:
		await get_tree().physics_frame
		if get_signal_emit_count(respawner, "respawned") > 0:
			break
	assert_signal_emitted(respawner, "respawned")
	assert_almost_eq(avatar.global_position, spawn.origin, Vector3.ONE * 0.5, "back at the lobby")
	assert_almost_eq(avatar.velocity.length(), 0.0, 1.0, "fall speed reset")


## Android review P2: physics interpolation is on, and a teleport doesn't
## slide the avatar or the camera from the old place.
func test_teleport_resets_interpolation() -> void:
	assert_true(ProjectSettings.get_setting("physics/common/physics_interpolation"), "interpolation on")
	var avatar := AvatarController.new()
	add_child_autofree(avatar)
	await wait_physics_frames(2)
	avatar.teleport(Transform3D(Basis(), Vector3(30, 2, -12)))
	assert_almost_eq(avatar.get_global_transform_interpolated().origin, Vector3(30, 2, -12), Vector3.ONE * 0.01,
		"no glide from the old spot")
	await wait_process_frames(1)
	var rig := avatar.camera_rig
	if rig:
		assert_almost_eq(rig.global_position, Vector3(30, 2 + rig.head_height, -12), Vector3.ONE * 0.05, "the camera follows at once")
