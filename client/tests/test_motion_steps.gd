extends GutTest
## Motion's in-between frames, with its clock held (Motion.manual) and
## stepped so they are exact on any machine: easing, pages, cross-fades,
## staggers, tickers, bursts and hero flights.

var _saved_reduce := false
var _scale_size := Vector2i.ZERO


func before_each() -> void:
	_scale_size = get_tree().root.content_scale_size
	_saved_reduce = Motion.reduce_motion
	Motion.reduce_motion = false
	Motion.manual = true


func after_each() -> void:
	Motion.step(10.0)
	Motion.manual = false
	Motion.reduce_motion = _saved_reduce
	Snackbar.clear_all()
	get_tree().root.content_scale_size = _scale_size  # later tests lay out at the usual size


## A phone-sized canvas (short side under 600 dp, whatever the window).
func _phone() -> bool:
	get_tree().root.content_scale_size = Vector2i(360, 360)
	await wait_process_frames(1)
	return Ui.is_compact(get_viewport())


func _host(size := Vector2(400, 800)) -> Control:
	var layer := CanvasLayer.new()
	layer.layer = 120  # above the test runner's own UI
	add_child_autofree(layer)
	var host := Control.new()
	host.size = size
	layer.add_child(host)
	return host


func _panel(host: Control, at := Vector2(0, 0), size := Vector2(400, 800)) -> Control:
	var p := PanelContainer.new()
	host.add_child(p)
	p.position = at
	p.size = size
	return p


func test_curves_start_at_zero_and_end_at_one() -> void:
	for e: int in Motion.Ease.values():
		assert_almost_eq(Motion.curve(e, 0.0), 0.0, 0.0001, "ease %d starts at 0" % e)
		assert_almost_eq(Motion.curve(e, 1.0), 1.0, 0.0001, "ease %d ends at 1" % e)
	var most := 0.0
	for i in 101:
		most = maxf(most, Motion.curve(Motion.Ease.SPRING, i / 100.0))
	assert_between(most, 1.01, 1.04, "a light spring: a few percent past, then settles")
	assert_lt(Motion.curve(Motion.Ease.EXIT, 0.5), 0.5, "leaving starts slow")
	assert_gt(Motion.curve(Motion.Ease.EMPHASIZED, 0.5), Motion.curve(Motion.Ease.STANDARD, 0.5),
		"entering gets there sooner")
	assert_eq(Motion.ease_of(Motion.Kind.SHEET), Motion.Ease.SPRING)
	assert_eq(Motion.ease_of(Motion.Kind.POP), Motion.Ease.EMPHASIZED)


func test_a_bottom_sheet_springs_slightly_past_its_place() -> void:
	var host := _host()
	var p := _panel(host, Vector2.ZERO, Vector2(400, 300))
	p.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	p.offset_top = -300.0
	p.visible = false
	Motion.show(p, Motion.Kind.SHEET)
	var highest := INF
	for i in 20:
		Motion.step(Motion.STANDARD / 20.0)
		highest = minf(highest, p.offset_top)
	assert_lt(highest, -300.0, "went a little past its resting place")
	assert_gt(highest, -300.0 - 300.0 * 0.05, "but only a little")
	assert_eq(p.offset_top, -300.0, "and ends at rest")


func test_page_push_slides_on_phones_and_both_stay_drawn() -> void:
	var host := _host(Vector2(400, 800))
	var a := _panel(host)
	var b := _panel(host)
	b.visible = false
	if not await _phone():
		pending("the test window is not compact here")
		return
	Motion.page(a, b, true)
	assert_true(a.visible and b.visible, "both drawn while they move")
	assert_almost_eq(b.position.x, 400.0, 1.0, "the new page starts a page to the right")
	Motion.step(Motion.STANDARD * 0.5)
	assert_between(b.position.x, 0.0, 400.0, "on its way")
	assert_lt(a.position.x, 0.0, "the old page drifts left")
	assert_gt(a.position.x, -400.0 * Motion.PAGE_PARALLAX - 1.0, "by a fraction of the width")
	Motion.step(1.0)
	assert_false(a.visible, "the old page ends hidden")
	assert_eq(a.position, Vector2.ZERO, "and back in its place for next time")
	assert_eq(b.position, Vector2.ZERO)
	assert_almost_eq(b.modulate.a, 1.0, 0.001)


func test_page_pop_with_nothing_under_slides_off_to_the_right() -> void:
	var host := _host(Vector2(400, 800))
	var a := _panel(host)
	if not await _phone():
		pending("the test window is not compact here")
		return
	var tween := Motion.page(a, null, false)
	assert_not_null(tween)
	Motion.step(Motion.STANDARD * 0.5)
	assert_gt(a.position.x, 0.0, "moves right")
	Motion.step(1.0)
	assert_false(a.visible)


## A drill-down's list sits in a container: it keeps its place and stays
## drawn while it leaves, and the container lays out only what stays.
func test_a_page_leaving_a_container_keeps_its_place() -> void:
	var host := _host(Vector2(400, 800))
	var row := HBoxContainer.new()
	row.size = Vector2(400, 800)
	host.add_child(row)
	var nav := Panel.new()
	nav.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var body := Panel.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.visible = false
	row.add_child(nav)
	row.add_child(body)
	Motion.manual = false
	await wait_process_frames(2)
	Motion.manual = true
	assert_almost_eq(nav.size.x, 400.0, 1.0)
	nav.visible = false  # the screen's layout hides the list first
	body.visible = true
	Motion.page(nav, body, true)
	assert_true(nav.visible and nav.top_level, "lifted out of the layout while it leaves")
	await wait_process_frames(2)
	assert_almost_eq(body.size.x, 400.0, 1.0, "the container gave the whole width to the new page")
	assert_almost_eq(nav.size.x, 400.0, 1.0, "the old one kept its size")
	Motion.step(1.0)
	assert_false(nav.visible)
	assert_false(nav.top_level, "back in the layout for next time")


func test_crossfade_with_a_shift_moves_towards_the_tab() -> void:
	var host := _host()
	var a := _panel(host)
	var b := _panel(host)
	b.visible = false
	Motion.crossfade(a, b, Motion.FAST, Vector2(Motion.TAB_SHIFT_DP, 0))
	assert_almost_eq(b.position.x, Ui.dp(Motion.TAB_SHIFT_DP), 0.5, "comes from the side of the new tab")
	Motion.step(Motion.FAST * 0.5)
	assert_lt(a.position.x, 0.0, "the old content goes the other way")
	Motion.step(1.0)
	assert_false(a.visible)
	assert_eq(b.position, Vector2.ZERO)


func test_stagger_keeps_the_layout_and_caps_the_delay() -> void:
	var host := _host()
	var box := VBoxContainer.new()
	host.add_child(box)
	var items: Array = []
	for i in 12:
		var l := Label.new()
		l.text = "Row %d" % i
		box.add_child(l)
		items.append(l)
	var hidden := Label.new()
	box.add_child(hidden)
	hidden.visible = false
	items.append(hidden)
	Motion.manual = false
	await wait_process_frames(2)
	Motion.manual = true
	var height := box.size.y
	Motion.stagger(items, Motion.Kind.NUDGE)
	assert_false(hidden.visible, "hidden items stay hidden")
	for i in 12:
		assert_true((items[i] as Label).visible, "visible, only transparent: the layout holds")
		assert_eq((items[i] as Label).modulate.a, 0.0)
	await wait_process_frames(1)
	assert_eq(box.size.y, height, "no relayout while they arrive")
	Motion.step(Motion.STAGGER_STEP * 2.5 + 0.001)
	assert_gt((items[0] as Label).modulate.a, 0.0, "the first is on its way")
	assert_eq((items[5] as Label).modulate.a, 0.0, "a later one still waits")
	Motion.step((Motion.STAGGER_MAX - 3) * Motion.STAGGER_STEP)
	assert_gt((items[11] as Label).modulate.a, 0.0, "past the cap, the rest come with the last")
	Motion.step(1.0)
	for i in 12:
		assert_almost_eq((items[i] as Label).modulate.a, 1.0, 0.001)


func test_count_ticks_to_the_new_number() -> void:
	var l := Label.new()
	add_child_autofree(l)
	Motion.count(l, 0, 100, func(n: int) -> String: return "%d coins" % n)
	Motion.step(Motion.COUNT_TIME * 0.3)
	var mid := l.text.to_int()
	assert_between(mid, 1, 99, "counting: %s" % l.text)
	Motion.step(1.0)
	assert_eq(l.text, "100 coins")
	Motion.reduce_motion = true
	Motion.count(l, 100, 40)
	assert_eq(l.text, "40", "Reduce motion: the new value at once")


func test_burst_is_one_particle_node_and_off_with_reduce_motion() -> void:
	var p := Motion.burst(Vector2(100, 100))
	assert_not_null(p)
	assert_true(p is GPUParticles2D)
	assert_eq(p.amount, Motion.BURST_DOTS)
	assert_true(p.one_shot and p.emitting)
	assert_eq(p.get_parent(), UiStack.host(UiStack.Layer.SNACKBAR))
	p.queue_free()
	Motion.reduce_motion = true
	assert_null(Motion.burst(Vector2(100, 100)))


func test_a_right_answer_picked_bursts() -> void:
	var host := _host()
	var b := ChoiceButton.make(0, "Paris")
	host.add_child(b)
	var before := UiStack.host(UiStack.Layer.SNACKBAR).get_child_count()
	b.state = ChoiceButton.State.RIGHT
	assert_eq(UiStack.host(UiStack.Layer.SNACKBAR).get_child_count(), before, "not picked: no burst")
	b.state = ChoiceButton.State.CHOSEN
	b.state = ChoiceButton.State.RIGHT
	var after := UiStack.host(UiStack.Layer.SNACKBAR).get_children()
	assert_eq(after.size(), before + 1, "picked and right: a burst")
	after.back().queue_free()


func test_hero_flies_from_the_tapped_picture() -> void:
	var host := _host(Vector2(1280, 800))
	var from := Thumbnail.make(Color.CORNFLOWER_BLUE)
	host.add_child(from)
	from.position = Vector2(40, 600)
	from.size = Vector2(160, 90)
	var to := Thumbnail.new()
	host.add_child(to)
	to.position = Vector2(480, 200)
	to.size = Vector2(320, 180)
	Motion.hero_from(from)
	assert_true(Motion.hero_to(to), "a flight was waiting")
	var fly := UiStack.host(UiStack.Layer.SNACKBAR).get_node_or_null(^"Hero") as Control
	assert_not_null(fly)
	assert_eq(fly.position, from.get_global_rect().position, "starts on the card")
	assert_almost_eq(fly.scale.x, 0.5, 0.001, "at the card's size (by scale, never size)")
	assert_eq(fly.size, to.size)
	Motion.step(Motion.SLOW)
	assert_eq(fly.position, to.get_global_rect().position, "lands on the loading card")
	assert_false(Motion.hero_to(to), "one flight per tap")
	Motion.step(1.0)
	await wait_process_frames(1)
	assert_false(is_instance_valid(fly), "gone once it landed")


func test_press_pulse_returns_to_rest() -> void:
	var b := Button.new()
	b.size = Vector2(64, 64)
	add_child_autofree(b)
	Motion.press(b, true)
	Motion.step(Motion.FAST * 0.4)
	assert_gt(b.scale.x, 1.0, "a round button swells")
	Motion.step(1.0)
	assert_eq(b.scale, Vector2.ONE)
	Motion.press(b)
	Motion.step(Motion.FAST * 0.4)
	assert_almost_eq(b.scale.x, 0.97, 0.001, "a card dips to 97%")
	Motion.step(1.0)
	assert_eq(b.scale, Vector2.ONE)
