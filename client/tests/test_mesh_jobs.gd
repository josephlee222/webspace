extends GutTest
## MeshJobs: meshes made on worker threads for the creator and the build
## canvases, handed back on the main thread.


func test_results_come_back_with_their_key() -> void:
	var jobs := MeshJobs.new(4, "test")
	for i in 3:
		jobs.start(["layer", i], func() -> int: return i * 10)
	assert_false(jobs.is_empty())
	var got := {}
	for m in jobs.finish():
		got[m.key] = m.result
		assert_true(m.newest)
	assert_eq(got, {["layer", 0]: 0, ["layer", 1]: 10, ["layer", 2]: 20})
	assert_true(jobs.is_empty())
	assert_eq(jobs.take(), [] as Array[MeshJobs.Made], "handed over once")


func test_a_newer_job_for_a_key_makes_the_first_old_news() -> void:
	var jobs := MeshJobs.new(4, "test")
	jobs.start("a", func() -> String: return "first")
	jobs.start("a", func() -> String: return "second")
	jobs.start("b", func() -> String: return "other")
	var newest := {}
	var made := jobs.finish()
	assert_eq(made.size(), 3, "old results still come: owners count them")
	for m in made:
		if m.newest:
			newest[m.key] = m.result
	assert_eq(newest, {"a": "second", "b": "other"})


func test_an_urgent_job_is_waited_for_the_frame_after() -> void:
	var jobs := MeshJobs.new(1, "test")
	jobs.start("edit", func() -> bool:
		OS.delay_msec(60)
		return true, true)
	assert_true(jobs.full())
	assert_eq(jobs.take().size(), 0, "not in the frame it started")
	await wait_process_frames(1)
	var made := jobs.take()
	assert_eq(made.size(), 1, "a frame later it is in, however long it takes")
	assert_true(jobs.is_empty())


func test_a_slow_job_never_holds_a_frame() -> void:
	var jobs := MeshJobs.new(1, "test")
	var gate := Semaphore.new()
	jobs.start("slow", func() -> bool:
		gate.wait()
		return true)
	await wait_process_frames(2)
	assert_eq(jobs.take().size(), 0)
	gate.post()
	assert_eq(jobs.finish().size(), 1)


func test_waiting_keeps_rendering_calls_from_workers_going() -> void:
	# A space being built on a worker waits for the main thread to answer its
	# rendering calls, and holds up the jobs queued behind it. A plain wait
	# here never returns.
	var mesh := RenderingServer.mesh_create()
	var jobs := MeshJobs.new(8, "test")
	for i in 8:
		jobs.start(i, func() -> int: return RenderingServer.mesh_get_surface_count(mesh))
	var made := jobs.finish()
	assert_eq(made.size(), 8)
	for m in made:
		assert_eq(m.result, 0)
	RenderingServer.free_rid(mesh)
