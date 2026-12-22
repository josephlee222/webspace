class_name AppHost
extends RefCounted
## Starts the whole app in a viewport of its own for a test, with its settings
## in `settings_path`. The app goes when the test ends.


## The app started with `args`, two frames in.
static func start(test: GutTest, settings_path: String, args: PackedStringArray, size := Vector2i(1280, 800)) -> Node:
	var vp := SubViewport.new()
	vp.size = size
	vp.disable_3d = true
	test.add_child_autofree(vp)
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = args
	main.settings_path = settings_path
	vp.add_child(main)
	await test.wait_process_frames(2)
	return main


## The app with the plaza loaded.
static func in_plaza(test: GutTest, settings_path: String, size := Vector2i(1280, 800)) -> Node:
	var main := await start(test, settings_path, PackedStringArray(["--space=" + TestSamples.plaza_glb()]), size)
	for i in 600:
		if main.runtime.state == SpaceRuntime.State.READY:
			break
		await test.wait_process_frames(1)
	test.assert_eq(main.runtime.state, SpaceRuntime.State.READY, "the plaza loaded")
	await test.wait_process_frames(2)
	return main
