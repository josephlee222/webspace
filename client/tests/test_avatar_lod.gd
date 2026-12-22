extends GutTest
## Remote avatars drop detail with distance: full, 10 Hz animation without
## shadows, then a capsule.

var _viewer: Node3D
var _av: RemoteAvatar


func before_each() -> void:
	_viewer = Node3D.new()
	add_child_autofree(_viewer)
	_av = RemoteAvatar.new()
	add_child_autofree(_av)
	_av.setup(7, "Ada", "builtin:ada")
	_av.lod_viewer = _viewer


func _at(dist: float) -> void:
	_av.position = Vector3(dist, 0, 0)
	_av.update_lod()


func test_levels_with_hysteresis() -> void:
	var lod := RemoteAvatar.Lod
	assert_eq(RemoteAvatar.lod_for(10.0, lod.FULL), lod.FULL)
	assert_eq(RemoteAvatar.lod_for(31.0, lod.FULL), lod.FULL, "2 m past the edge before it changes")
	assert_eq(RemoteAvatar.lod_for(33.0, lod.FULL), lod.MID)
	assert_eq(RemoteAvatar.lod_for(29.0, lod.MID), lod.MID)
	assert_eq(RemoteAvatar.lod_for(27.0, lod.MID), lod.FULL)
	assert_eq(RemoteAvatar.lod_for(81.0, lod.MID), lod.MID)
	assert_eq(RemoteAvatar.lod_for(83.0, lod.MID), lod.FAR)
	assert_eq(RemoteAvatar.lod_for(79.0, lod.FAR), lod.FAR)
	assert_eq(RemoteAvatar.lod_for(77.0, lod.FAR), lod.MID)
	assert_eq(RemoteAvatar.lod_for(200.0, lod.FULL), lod.FAR, "jumps straight to far")


func test_full_mid_far() -> void:
	assert_not_null(_av.animator, "ada has an animator")
	_at(5.0)
	assert_eq(_av.lod, RemoteAvatar.Lod.FULL)
	assert_eq(_av.animator.callback_mode_process, AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE)

	_at(50.0)
	assert_eq(_av.lod, RemoteAvatar.Lod.MID)
	assert_eq(_av.animator.callback_mode_process, AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL)
	assert_true(_av.visual.visible)
	for g: GeometryInstance3D in _av.visual.find_children("*", "GeometryInstance3D", true, false):
		assert_eq(g.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	_at(120.0)
	assert_eq(_av.lod, RemoteAvatar.Lod.FAR)
	assert_false(_av.visual.visible)
	assert_false(_av.animator.active)
	assert_false(_av.name_tag.visible)
	assert_not_null(_av.impostor)
	assert_true(_av.impostor.visible)

	_at(5.0)
	assert_eq(_av.lod, RemoteAvatar.Lod.FULL)
	assert_true(_av.visual.visible)
	assert_true(_av.animator.active)
	assert_false(_av.impostor.visible)
	for g: GeometryInstance3D in _av.visual.find_children("*", "GeometryInstance3D", true, false):
		assert_eq(g.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON)


func test_mid_still_animates_at_10_hz() -> void:
	_at(50.0)
	_av.apply({"position": _av.position, "rotation": Quaternion(), "velocity": Vector3(3, 0, 0), "flags": 1, "anim": 1})
	var before: Variant = _av.animator.get("parameters/locomotion/blend_position")
	var playback: AnimationNodeStateMachinePlayback = _av.animator.get("parameters/playback")
	# Tenths of a second, not frames: without a screen a fast machine runs dozens
	# of frames before the first one is due.
	await wait_until(func() -> bool: return playback.get_current_play_position() > 0.0, 2.0)
	assert_gt(playback.get_current_play_position(), 0.0, "animation moved at MID (was %s)" % [before])


## v0.3.1 AV.6: a built-in shows its 5 cm far copy at MID and its full mesh
## otherwise, one at a time, keeping the hysteresis.
func test_built_ins_swap_to_their_far_copy_at_mid() -> void:
	var far := _av.far_mesh
	assert_not_null(far, "ada carries ada_far")
	if far == null:
		return
	var full := _av.model.find_child("ada_mesh") as MeshInstance3D
	_at(5.0)
	assert_true(full.visible)
	assert_false(far.visible, "FULL: the full mesh only")
	_at(50.0)
	assert_false(full.visible)
	assert_true(far.visible, "MID: the far copy only")
	_at(29.0)
	assert_true(far.visible, "still MID inside the hysteresis")
	_at(27.0)
	assert_true(full.visible)
	assert_false(far.visible, "back to FULL")
	_at(120.0)
	assert_false(_av.visual.visible, "FAR: the capsule instead")


func test_shared_avatars_keep_their_own_meshes() -> void:
	# A shared file's node names are anyone's: even one with a node named
	# like a far copy (here a built-in file shared as a custom avatar) is
	# shown as its author made it.
	_av.custom_scene = AvatarCatalog.scene(&"bo")
	_av.wear_custom(true)
	assert_true(_av.wearing_custom)
	assert_null(_av.far_mesh, "no far copy for a shared avatar")
	_at(50.0)
	assert_true((_av.model.find_child("bo_mesh") as MeshInstance3D).visible, "MID keeps its own mesh")
