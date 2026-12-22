extends GutTest
## Android review batch A6: device tier from the GPU, thermal headroom, a
## cheaper touch hit test, memory pressure.

const GB := 1024 * 1024 * 1024


func after_each() -> void:
	Engine.max_fps = 0


# --- P4 device tier ----------------------------------------------------------------


func test_weak_gpus_make_a_phone_low() -> void:
	var tier := QualityManager.Tier
	assert_eq(QualityManager.detect_tier(false, 2 * GB, "Mali-G52 MC2"), tier.HIGH, "desktops stay high")
	assert_eq(QualityManager.detect_tier(true, 6 * GB, "Adreno (TM) 620"), tier.MID, "Pixel 4a 5G, the target")
	assert_eq(QualityManager.detect_tier(true, 6 * GB, "Mali-G52 MC2"), tier.LOW, "weak Mali despite the RAM")
	assert_eq(QualityManager.detect_tier(true, 4 * GB, "PowerVR Rogue GE8320"), tier.LOW, "PowerVR")
	assert_eq(QualityManager.detect_tier(true, 8 * GB, "Adreno (TM) 540"), tier.LOW, "Adreno 5xx")
	assert_eq(QualityManager.detect_tier(true, 8 * GB, "Adreno (TM) 740"), tier.MID, "a fast Adreno is still a phone")
	assert_eq(QualityManager.detect_tier(true, 8 * GB, "Mali-G710 MC10"), tier.MID, "G710 is not G71")
	assert_eq(QualityManager.detect_tier(true, 3 * GB, "Adreno (TM) 730"), tier.LOW, "under 4 GB")
	assert_eq(QualityManager.detect_tier(true, 0, ""), tier.MID, "nothing known: mid")


## A browser costs more per draw call and hides the GPU's name.
func test_browsers_start_a_step_lower() -> void:
	var tier := QualityManager.Tier
	assert_eq(QualityManager.detect_tier(false, 0, "WebKit WebGL", true), tier.MID, "a computer")
	assert_eq(QualityManager.detect_tier(true, 0, "WebKit WebGL", true), tier.LOW, "a phone")


func _qm() -> QualityManager:
	var vp := SubViewport.new()
	add_child_autofree(vp)
	var qm := QualityManager.new()
	qm.target_viewport = vp
	qm.thermal_source = func() -> Thermal.State: return Thermal.State.UNKNOWN
	qm.headroom_source = func() -> float: return -1.0
	qm.power_save_source = func() -> bool: return false
	add_child_autofree(qm)
	qm.set_process(false)
	qm.setup(QualityManager.Tier.MID)
	return qm


func test_thermal_headroom_lowers_the_scale_before_it_gets_hot() -> void:
	var qm := _qm()
	assert_eq(qm.render_scale, 1.0)
	qm.apply_headroom(0.5)
	assert_false(qm.warm)
	qm.apply_headroom(0.9)
	assert_true(qm.warm, "throttling forecast")
	assert_almost_eq(qm.render_scale, QualityManager.WARM_MAX_SCALE, 0.001, "down at once")
	assert_almost_eq(qm.max_scale(), QualityManager.WARM_MAX_SCALE, 0.001, "and can't climb back")
	qm.apply_headroom(0.75)
	assert_true(qm.warm, "stays warm until it cools properly")
	qm.apply_headroom(-1.0)
	assert_true(qm.warm, "unknown readings change nothing")
	qm.apply_headroom(0.6)
	assert_false(qm.warm)
	assert_eq(qm.max_scale(), 1.0, "may rise again")
	assert_eq(qm.fps_cap, QualityManager.PHONE_FPS if Platform.is_mobile() else 0, "the cap is not touched")


func test_warm_never_goes_under_the_person_or_tier_floor() -> void:
	var qm := _qm()
	qm.setup(QualityManager.Tier.HIGH)  # floor 0.8
	qm.user_max_scale = 0.7
	qm.apply_headroom(0.95)
	assert_gte(qm.max_scale(), qm.min_scale())


# --- P5 touch hit test ---------------------------------------------------------------


func test_hit_test_skips_hidden_and_clipped_subtrees() -> void:
	var layer := CanvasLayer.new()
	add_child_autofree(layer)
	var screen := Control.new()
	screen.size = Vector2(1280, 720)
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(screen)
	var hidden := Control.new()  # a closed settings screen with many rows
	hidden.visible = false
	screen.add_child(hidden)
	for i in 300:
		var b := Button.new()
		b.size = Vector2(100, 40)
		hidden.add_child(b)
	var log := VBoxContainer.new()  # chat lines, clipped to their box
	log.clip_contents = true
	log.position = Vector2(900, 0)
	log.size = Vector2(300, 200)
	log.mouse_filter = Control.MOUSE_FILTER_IGNORE
	screen.add_child(log)
	for i in 80:
		var l := Label.new()
		l.text = "line %d" % i
		log.add_child(l)
	var chat := Button.new()
	chat.position = Vector2(1100, 600)
	chat.size = Vector2(80, 80)
	screen.add_child(chat)
	var t := TouchControls.new()
	t.always_show = true
	screen.add_child(t)
	screen.move_child(t, 0)  # under the buttons, as in the HUD
	# The hit test looks in the app's UiStack layers first; toasts or sheets
	# other tests leave there would add to the visit counts, so they are
	# hidden while this test counts (hidden layers are not walked).
	var stack := get_tree().root.get_node_or_null(^"UiStack")
	var shown: Array[CanvasLayer] = []
	if stack:
		for other in stack.get_children():
			if other is CanvasLayer and (other as CanvasLayer).visible:
				shown.append(other)
				(other as CanvasLayer).visible = false
	await wait_process_frames(1)

	assert_true(t._gui_at(Vector2(1140, 640)), "the chat button takes its tap")
	assert_lt(t.hit_test_visits, 10, "hidden rows and the clipped log were skipped")
	assert_false(t._gui_at(Vector2(200, 500)), "open ground is the stick's")
	assert_lt(t.hit_test_visits, 10)
	assert_false(t._gui_at(Vector2(950, 100)), "labels don't block")
	assert_gt(t.hit_test_visits, 80, "inside the log every line is looked at")
	for other in shown:
		other.visible = true


# --- P6 memory -----------------------------------------------------------------------


func test_low_memory_is_read_from_the_memory_info() -> void:
	assert_false(MemoryWatch.is_low({}), "not reported")
	assert_false(MemoryWatch.is_low({physical = 4 * GB, available = GB}))
	assert_true(MemoryWatch.is_low({physical = 4 * GB, available = 200 * 1024 * 1024}), "under 300 MB")
	assert_true(MemoryWatch.is_low({physical = 16 * GB, available = GB}), "under 10%")


func test_memory_watch_polls_and_waits_between_warnings() -> void:
	var w := MemoryWatch.new()
	var info := {physical = 4 * GB, available = GB}
	w.info_source = func() -> Dictionary: return info
	add_child_autofree(w)
	w.set_process(false)
	watch_signals(w)
	w._process(MemoryWatch.POLL_S)
	assert_signal_emit_count(w, "low_memory", 0)
	info.available = 100 * 1024 * 1024
	w._process(MemoryWatch.POLL_S)
	assert_signal_emit_count(w, "low_memory", 1, "polled low")
	w._notification(Node.NOTIFICATION_OS_MEMORY_WARNING)
	assert_signal_emit_count(w, "low_memory", 1, "not again within the cooldown")
	w._process(MemoryWatch.COOLDOWN_S)
	w._notification(Node.NOTIFICATION_OS_MEMORY_WARNING)
	assert_signal_emit_count(w, "low_memory", 2, "the OS warning after the cooldown")
	w.poll = false
	w._process(MemoryWatch.COOLDOWN_S + MemoryWatch.POLL_S)
	assert_signal_emit_count(w, "low_memory", 2, "no polling on desktop")


func test_chunks_shrink_their_radius_under_memory_pressure() -> void:
	var chunk := {id = "far", min = Vector3(48, 0, -1), max = Vector3(50, 2, 1)}  # 48 m away
	var normal := ChunkStreamer.plan([chunk], Vector3.ZERO, Vector3.FORWARD, {}, 0)
	assert_eq(normal.load.size(), 1, "inside 60 m: loads")
	var low := ChunkStreamer.plan([chunk], Vector3.ZERO, Vector3.FORWARD, {}, 0, ChunkStreamer.LOW_MEMORY_SCALE)
	assert_eq(low.load.size(), 0, "outside 30 m under pressure")
	var loaded := {"far": {status = ChunkStreamer.Status.LOADED}}
	var unload := ChunkStreamer.plan([chunk], Vector3.ZERO, Vector3.FORWARD, loaded, 0, ChunkStreamer.LOW_MEMORY_SCALE)
	assert_eq(unload.unload, PackedStringArray(["far"]), "past 45 m: freed")

	var s := ChunkStreamer.new()
	add_child_autofree(s)
	s.trim_memory()
	assert_eq(s.radius_scale, ChunkStreamer.LOW_MEMORY_SCALE)
	s._process(ChunkStreamer.RELAX_AFTER_S + 0.1)
	assert_eq(s.radius_scale, 1.0, "grows back after a quiet minute")


func test_weaker_tiers_stream_shorter_rings() -> void:
	var q := QualityManager.new()
	add_child_autofree(q)
	var scales := []
	for t in [QualityManager.Tier.LOW, QualityManager.Tier.MID, QualityManager.Tier.HIGH]:
		q.setup(t)
		scales.append(q.ring_scale())
	assert_eq(scales[2], 1.0, "High draws every ring as far as the space asks")
	assert_true(scales[0] < scales[1] and scales[1] < scales[2], "Low < Medium < High: %s" % [scales])

	var s := ChunkStreamer.new()
	add_child_autofree(s)
	s.tier_scale = scales[0]
	s.trim_memory()
	assert_almost_eq(s.scale(), scales[0] * ChunkStreamer.LOW_MEMORY_SCALE, 1e-6, "memory pressure shrinks it further")
