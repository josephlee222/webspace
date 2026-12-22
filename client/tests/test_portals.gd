extends GutTest
## OMI_link portals resolve against the manifest URL, the preview card shows
## the host and cancels on step-back, same-space links teleport, and Back
## returns to the portal you left through.

const TinyHttpServer := preload("res://tests/helpers/tiny_http_server.gd")
const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")

var _a: TinyHttpServer  # "server A": plaza and a gallery on the same origin
var _b: TinyHttpServer  # "server B": another origin
var _runtime: SpaceRuntime
var _cache := ""


func before_each() -> void:
	_a = TinyHttpServer.new()
	_b = TinyHttpServer.new()
	assert_true(_a.start() and _b.start())
	var plaza := GlbBuilder.space(
		{"lobby": [0, 0, 0], "fountain": [5, 0, 5]},
		[
			{"name": "ToGallery", "uri": "../gallery", "at": [0, 0, -6], "title": "Gallery"},
			{"name": "ToFountain", "uri": "#fountain", "at": [3, 0, 0]},
			{"name": "ToB", "uri": _b.url("/hall#door"), "at": [-6, 0, 0]},
			{"name": "Broken", "uri": "https://exa mple.org/", "at": [9, 0, 9]},
			{"name": "ToMoved", "uri": "../moved#door", "at": [6, 0, 6]},
		]
	)
	var gallery := GlbBuilder.space({"entry": [0, 0, 0]}, [{"name": "Back", "uri": "plaza"}])
	var hall := GlbBuilder.space({"start": [0, 0, 0], "door": [2, 0, 7]}, [])
	_a.add_space("/plaza", "Plaza", plaza, "lobby")
	_a.add_space("/gallery", "Gallery", gallery)
	_b.add_space("/hall", "Hall", hall)
	_a.redirects["/moved"] = _b.url("/hall")  # wsd [[redirect]]
	_cache = OS.get_cache_dir().path_join("webspace-gut-portal-%d" % Time.get_ticks_usec())
	_runtime = SpaceRuntime.new()
	_runtime.cache_dir = _cache
	add_child_autofree(_runtime)


func after_each() -> void:
	_a.stop()
	_b.stop()
	_runtime.free()
	_remove_dir(_cache)


func test_links_resolve_against_the_manifest_url() -> void:
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	var p := _portals()
	assert_eq(p.size(), 5)
	# The manifest lives at /plaza/space.json, so "../gallery" is a sibling.
	assert_eq(p.ToGallery.target, _a.url("/gallery"))
	assert_eq(p.ToGallery.title, "Gallery")
	assert_eq(p.ToFountain.target, _a.url("/plaza/space.json#fountain"))
	assert_eq(p.ToB.target, _b.url("/hall#door"), "absolute links are kept")
	assert_eq(p.Broken.target, "", "a bad link is disabled, not followed")
	assert_true(_runtime.is_same_space(p.ToFountain.target))
	assert_false(_runtime.is_same_space(p.ToGallery.target))
	# Default trigger box, standing on the node's origin.
	var shape := (p.ToGallery as Portal).get_child(0) as CollisionShape3D
	assert_eq((shape.shape as BoxShape3D).size, OmiLinkExtension.DEFAULT_SIZE)
	assert_almost_eq(shape.position.y, OmiLinkExtension.DEFAULT_SIZE.y * 0.5, 0.001)
	assert_not_null(p.ToGallery.get_node_or_null("PortalSurface"), "unframed portals get a visible pane")


func test_same_space_link_teleports() -> void:
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	watch_signals(_runtime)
	_runtime.open_portal(_portals().ToFountain)
	assert_signal_emitted(_runtime, "teleport_requested")
	var xf: Transform3D = get_signal_parameters(_runtime, "teleport_requested")[0]
	assert_eq(xf.origin, Vector3(5, 0, 5))
	assert_eq(_runtime.history.size(), 1, "teleporting is not navigation")
	assert_eq(_runtime.state, SpaceRuntime.State.READY)


func test_back_returns_to_the_portal_you_left_through() -> void:
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	var portal: Portal = _portals().ToB
	var expected := portal.return_transform()
	assert_gt(expected.origin.distance_to(portal.global_position), 0.9, "return point is in front")

	var r := await _do(func() -> void: _runtime.open_portal(portal))
	assert_eq(r.kind, "loaded", str(r))
	assert_eq(_runtime.current_manifest.title, "Hall")
	assert_eq(r.spawn.origin, Vector3(2, 0, 7), "lands at the named spawn on server B")

	r = await _do(func() -> void: _runtime.back())
	assert_eq(_runtime.current_manifest.title, "Plaza")
	assert_true(r.spawn.is_equal_approx(expected), "back lands at the portal, not the lobby")

	r = await _do(func() -> void: _runtime.forward())
	assert_eq(r.spawn.origin, Vector3(2, 0, 7))

	# Typing the address again spawns normally.
	r = await _do(func() -> void: _runtime.open(_a.url("/plaza")))
	assert_eq(r.spawn.origin, Vector3.ZERO)


## A phone 640 dp wide, and the longest the card says.
func test_card_stays_off_the_thumb_buttons_on_a_small_phone() -> void:
	var frame := Control.new()
	frame.size = Vector2(Ui.dp(640), Ui.dp(360))
	add_child_autofree(frame)
	var card := PortalCard.new()
	frame.add_child(card)
	card.set_compact(true)
	card.set_right_clearance(Ui.dp(140))
	card.model.delay = 30.0
	card.model.attach(_runtime)
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	_runtime.portal_entered.emit(_portals().ToB)
	Motion.finish_now(card.panel)
	await wait_process_frames(3)
	assert_true(card.model.paused)
	var r := card.panel.get_rect()
	assert_lte(r.end.x, frame.size.x - Ui.dp(140) + 1.0, "clear of the buttons: %s" % r)
	assert_gte(r.position.x, 0.0, "on the screen: %s" % r)
	assert_gte(r.position.y, 0.0, "on the screen: %s" % r)


func test_card_previews_cancels_and_goes() -> void:
	var card := PortalCard.new()
	card.model.delay = 0.2
	add_child_autofree(card)
	card.model.attach(_runtime)
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	var p := _portals()

	# Another server: called out on the card; plain http there pauses the
	# countdown until the person chooses.
	_runtime.portal_entered.emit(p.ToB)
	assert_true(card.panel.visible)
	assert_true(card.badge.visible, "Another server badge")
	assert_string_contains(card.host_label.text, "not secure")
	assert_true(card.model.paused, "not secure elsewhere: paused")
	assert_eq(card.go_button.text, "Try anyway")
	assert_true(card.status_chip.visible, "why it waits, as a warning chip")
	assert_eq(card.status_chip.text, "Not secure")
	assert_false(card.bar.visible, "no countdown bar while paused")
	await _until(func() -> bool: return card.title_label.text == "Hall")
	assert_eq(card.title_label.text, "Hall", "title comes from the target's manifest")
	_runtime.portal_exited.emit(p.ToB)
	Motion.finish_now(card.panel)
	assert_false(card.panel.visible, "stepping back cancels")
	for i in 20:
		await get_tree().process_frame
	assert_eq(_runtime.current_manifest.title, "Plaza", "a cancelled card does not navigate")

	# Same server: no call-out; staying in goes after the delay.
	var r := await _do(func() -> void: _runtime.portal_entered.emit(p.ToGallery))
	assert_eq(r.kind, "loaded")
	assert_eq(_runtime.current_manifest.title, "Gallery")
	Motion.finish_now(card.panel)
	assert_false(card.panel.visible)


func test_card_go_now_and_instant() -> void:
	var card := PortalCard.new()
	card.model.delay = 30.0
	add_child_autofree(card)
	card.model.attach(_runtime)
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	var p := _portals()
	# Same server: counting down; Go now skips the wait.
	_runtime.portal_entered.emit(p.ToGallery)
	assert_true(card.panel.visible)
	assert_false(card.model.paused)
	assert_string_contains(card.status_label.text, "Going in")
	var r := await _do(func() -> void: card.model.go_now())
	assert_eq(r.kind, "loaded")
	assert_eq(_runtime.current_manifest.title, "Gallery")
	# Instant (countdown 0): no card at all.
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	card.model.delay = 0.0
	r = await _do(func() -> void: _runtime.portal_entered.emit(_portals().ToGallery))
	assert_eq(r.kind, "loaded")
	Motion.finish_now(card.panel)
	assert_false(card.panel.visible)


func test_running_through_goes_and_stepping_back_cancels() -> void:
	var card := PortalCard.new()
	card.model.delay = 30.0
	add_child_autofree(card)
	card.model.attach(_runtime)
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	var p: Portal = _portals().ToGallery
	# glTF +Z faces the viewer: in front is +Z, through the back is -Z.
	var front := p.global_transform * Vector3(0, 1, 1)
	var back := p.global_transform * Vector3(0, 1, -1)
	assert_false(p.crossed_by(front), "in front: stepped back out")
	assert_true(p.crossed_by(back), "behind: went through")
	# Out through the back before the 30 s countdown ends: goes at once.
	_runtime.portal_entered.emit(p)
	assert_true(card.model.is_open())
	var r := await _do(func() -> void: _runtime.portal_crossed.emit(p))
	assert_eq(r.kind, "loaded")
	assert_eq(_runtime.current_manifest.title, "Gallery", "running through does not leave you behind the portal")
	# A card waiting for a choice (not secure) stays when crossed.
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	var to_b: Portal = _portals().ToB
	_runtime.portal_entered.emit(to_b)
	assert_true(card.model.paused)
	_runtime.portal_crossed.emit(to_b)
	assert_true(card.model.is_open(), "a paused card waits for the person")
	card.model.close()


func test_card_layouts() -> void:
	var holder := Control.new()
	holder.size = Vector2(1000, 600)
	add_child_autofree(holder)
	var card := PortalCard.new()
	holder.add_child(card)
	card.panel.visible = true
	card.set_compact(true)
	assert_false(card._box.vertical, "phones: a wide row")
	await wait_process_frames(2)
	var r := card.panel.get_rect()
	assert_almost_eq(r.end.y, 600.0 - Ui.dp(PortalCard.EDGE_DP), 1.0, "phones: along the bottom")
	assert_almost_eq(r.position.x, Ui.dp(PortalCard.SIDE_DP), 1.0)
	card.set_compact(false)
	assert_true(card._box.vertical, "larger screens: a column")
	await wait_process_frames(2)
	r = card.panel.get_rect()
	assert_almost_eq(r.end.y, 600.0 - Ui.dp(PortalCard.BOTTOM_DP), 1.0, "larger screens: above the bottom")
	assert_almost_eq(r.get_center().x, 500.0, 1.0, "centred")
	assert_eq(card.mouse_filter, Control.MOUSE_FILTER_IGNORE, "the full-size root lets taps through")


func test_card_skips_same_space_links() -> void:
	var card := PortalCard.new()
	add_child_autofree(card)
	card.model.attach(_runtime)
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	watch_signals(_runtime)
	_runtime.portal_entered.emit(_portals().ToFountain)
	Motion.finish_now(card.panel)
	assert_false(card.panel.visible)
	assert_signal_emitted(_runtime, "teleport_requested")


func test_local_file_keeps_absolute_links_only() -> void:
	var path := _cache.path_join("local.glb")
	DirAccess.make_dir_recursive_absolute(_cache)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(GlbBuilder.space({"s": [0, 0, 0]}, [
		{"name": "Abs", "uri": "https://example.org/x"},
		{"name": "Rel", "uri": "../x"},
	]))
	f.close()
	var r := await _do(func() -> void: _runtime.open_file(path))
	assert_eq(r.kind, "loaded")
	var p := _portals()
	assert_eq(p.Abs.target, "https://example.org/x")
	assert_eq(p.Rel.target, "")


# Portals of the current space by their glTF node name.
func _portals() -> Dictionary:
	var out := {}
	for n in _runtime.current_root.find_children("*", "Area3D", true, false):
		if n is Portal:
			out[String(n.get_parent().name)] = n
	return out


func _open(address: String) -> Dictionary:
	return await _do(func() -> void: _runtime.open(address))


## Runs `action` and waits for the next loaded/failed: {kind, spawn?, message?}.
func _do(action: Callable) -> Dictionary:
	var out := {}
	var on_loaded := func(_u: String, _m: Dictionary, _r: Node3D, spawn: Transform3D, _i: SpaceInfo) -> void:
		if out.is_empty():
			out.merge({"kind": "loaded", "spawn": spawn})
	var on_failed := func(kind: String, message: String, _u: String) -> void:
		if out.is_empty():
			out.merge({"kind": kind, "message": message})
	_runtime.loaded.connect(on_loaded)
	_runtime.failed.connect(on_failed)
	action.call()
	await _until(func() -> bool: return not out.is_empty())
	_runtime.loaded.disconnect(on_loaded)
	_runtime.failed.disconnect(on_failed)
	if out.is_empty():
		out.kind = "timeout"
	return out


func _until(done: Callable, timeout_ms := 20000) -> void:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not done.call() and Time.get_ticks_msec() < deadline:
		_a.poll()
		_b.poll()
		await get_tree().process_frame


func _remove_dir(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_remove_dir(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)


func test_redirect_to_another_server() -> void:
	var card := PortalCard.new()
	card.model.delay = 0.3
	add_child_autofree(card)
	card.model.attach(_runtime)
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	var p := _portals()
	assert_eq(p.ToMoved.target, _a.url("/moved#door"))
	var expected: Transform3D = p.ToMoved.return_transform()
	# The preview finds the real server (plain http, another server), so the
	# card pauses and asks; Try anyway goes.
	_runtime.portal_entered.emit(p.ToMoved)
	await _until(func() -> bool: return card.model.paused)
	assert_true(card.badge.visible, "the card learned the real server from the preview")
	assert_string_contains(card.host_label.text, "127.0.0.1:%d" % _b.port)
	var r := await _do(func() -> void: card.model.go_now())
	assert_eq(r.kind, "loaded", str(r))
	assert_eq(_runtime.current_url, _b.url("/hall#door"), "the address follows the redirect")
	assert_eq(r.spawn.origin, Vector3(2, 0, 7))
	r = await _do(func() -> void: _runtime.back())
	assert_eq(_runtime.current_manifest.title, "Plaza")
	assert_true(r.spawn.is_equal_approx(expected), "back lands in front of the portal")


## A space's logic offers a portal; the card says which space offered it,
## counts down while paused or not, and lapses by itself.
func test_logic_offer_lapses_or_goes() -> void:
	var card := PortalCard.new()
	add_child_autofree(card)
	card.model.attach(_runtime)
	assert_eq((await _open(_a.url("/plaza"))).kind, "loaded")
	card.model.offer(_a.url("/gallery"), "Gallery", "Plaza")
	assert_true(card.model.offered)
	assert_true(card.panel.visible)
	assert_string_contains(card.model.status_text(), "Plaza", "says which space offered it")
	assert_eq(card.model.action_text(), "Go")
	assert_true(card.model.counting())
	card.model.tick(PortalModel.OFFER_SECONDS + 0.1)
	assert_false(card.model.is_open(), "an offer lapses by itself")
	for i in 5:
		await get_tree().process_frame
	assert_eq(_runtime.current_manifest.title, "Plaza", "a lapsed offer does not navigate")
	card.model.offer(_a.url("/gallery"), "Gallery", "Plaza")
	var r := await _do(func() -> void: card.model.go_now())
	assert_eq(r.kind, "loaded")
	assert_eq(_runtime.current_manifest.title, "Gallery")
