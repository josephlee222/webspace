extends GutTest
## v0.3.1 (M19.6): nobody can walk or run off a sample space. From every
## spawn, an avatar runs in each of 8 directions until it stops (a wall, the
## edge walls, a hedge) and must still stand on the world. Before the edge
## walls, running through the plaza's farm arch dropped people off the
## world. Physics runs in a loop, not in real time.

const STEP := 1.0 / 60.0
const MAX_SECONDS := 40.0  # 180 m at run speed: past any sample's edge
const STUCK_SECONDS := 1.5  # no progress this long: a wall stopped it


## Runs straight on at run speed, whatever the keys say.
class RunInput:
	extends MoveInput
	var dir := Vector2.ZERO

	func get_move() -> Vector2:
		return dir

	func is_running() -> bool:
		return true


func _samples() -> Dictionary:
	return {
		"plaza": TestSamples.plaza_glb(),
		"gallery": TestSamples.gallery_glb(),
		"quiz": TestSamples.quiz_dir().path_join("scene.glb"),
		"farm": TestSamples.farm_dir().path_join("scene.glb"),
		"starter": TestSamples.starter_glb(),
	}


func test_nobody_runs_off_a_sample_space() -> void:
	for space_name: String in _samples():
		var r: SpaceLoader.Result = await SpaceLoader.new().load_glb(_samples()[space_name])
		assert_true(r.ok(), "%s: %s" % [space_name, r.message])
		if not r.ok():
			continue
		var space := r.root
		add_child(space)
		var info := SpaceInfo.from_scene(space)
		await get_tree().physics_frame
		await get_tree().physics_frame
		for spawn: String in info.spawn_points:
			var start := info.pick_spawn(spawn).origin
			for k in 8:
				var a := TAU * k / 8.0
				var end := _run(space, start, Vector2(sin(a), -cos(a)))
				assert_gt(end.y, start.y - 3.0,
					"%s: running %d degrees from spawn %s ends at %s, off the world" % [space_name, k * 45, spawn, end])
		space.free()


# Runs from `start` towards `dir` until stopped; returns where it ended.
func _run(space: Node3D, start: Vector3, dir: Vector2) -> Vector3:
	var avatar := AvatarController.new()
	var input := RunInput.new()
	input.dir = dir
	avatar.input = input
	avatar.add_child(input)
	space.add_child(avatar)
	avatar.global_position = start + Vector3.UP * 0.05
	var best := Vector3.ZERO
	var still := 0.0
	var t := 0.0
	while t < MAX_SECONDS and still < STUCK_SECONDS and avatar.global_position.y > start.y - 5.0:
		avatar._physics_process(STEP)
		t += STEP
		var flat := Vector2(avatar.global_position.x - start.x, avatar.global_position.z - start.z)
		var along := flat.dot(dir)
		if along > best.x + 0.05:
			best.x = along
			still = 0.0
		else:
			still += STEP
	var end := avatar.global_position
	avatar.free()
	return end
