extends GutTest
## v0.3.1 (M19-A): the camera stops at a portal's plane instead of ending up
## inside its swirl, and a space's edge walls stop avatars but not the
## camera.


func test_camera_stays_in_front_of_a_portal_behind_the_avatar() -> void:
	var world := Node3D.new()
	add_child_autofree(world)
	# A portal 2.5 m behind the avatar (the camera hangs back 3.5 m on +Z).
	var portal := Portal.create("https://example.org/x", OmiLinkExtension.DEFAULT_SIZE)
	portal.position = Vector3(0, 0, 2.5)
	world.add_child(portal)
	var anchor := Node3D.new()
	world.add_child(anchor)
	var rig := CameraRig.new()
	rig.pitch = 0.0
	anchor.add_child(rig)
	for i in 4:
		await get_tree().physics_frame
	assert_lt(rig.camera.global_position.z, 2.5, "the camera stays on the avatar's side of the portal")
	assert_gt(rig.camera.global_position.z, 1.5, "and as far back as it can")
	assert_eq(portal.get_node("CameraBlock").collision_layer, PhysicsLayers.CAMERA_BLOCK)


func test_avatars_meet_edge_walls_and_cameras_pass_them() -> void:
	var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(TestSamples.plaza_glb())
	assert_true(r.ok(), r.message)
	var space := r.root
	add_child_autofree(space)
	var walls := space.find_children("EdgeWalls", "CollisionObject3D", true, false)
	assert_eq(walls.size(), 1, "the plaza has its edge walls")
	if walls.size() == 1:
		var body := walls[0] as CollisionObject3D
		assert_eq(body.collision_layer, PhysicsLayers.AVATAR_BLOCK)
		assert_eq(body.get_child_count(), 4, "north, south, east, west")
	var avatar := AvatarController.new()
	add_child_autofree(avatar)
	assert_eq(avatar.collision_mask & PhysicsLayers.AVATAR_BLOCK, PhysicsLayers.AVATAR_BLOCK)
	var rig := CameraRig.new()
	add_child_autofree(rig)
	assert_eq(rig.arm.collision_mask & PhysicsLayers.AVATAR_BLOCK, 0, "the camera passes edge walls")
	assert_eq(rig.arm.collision_mask & PhysicsLayers.CAMERA_BLOCK, PhysicsLayers.CAMERA_BLOCK)
