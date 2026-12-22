extends GutTest
## M4.2/M4.7-M4.9: per-origin identity, PresenceSync and chat.
##
## The room tests run against a real wsd: set WSD_BIN to its path (CI builds
## it). Without it they are skipped, and the unit tests still run.

const FreePorts := preload("res://tests/helpers/free_ports.gd")
const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")

var _wsd_pid := -1
var _port := 0
var _data := ""
var _store_path := ""


func before_all() -> void:
	var bin := OS.get_environment("WSD_BIN")
	if bin == "" or not FileAccess.file_exists(bin):
		return
	_data = OS.get_cache_dir().path_join("webspace-gut-wsd-%d" % Time.get_ticks_usec())
	var dir := _data.path_join("room")
	DirAccess.make_dir_recursive_absolute(dir)
	var glb := GlbBuilder.space({"lobby": [0, 0, 0]}, [])
	var f := FileAccess.open(dir.path_join("scene.glb"), FileAccess.WRITE)
	f.store_buffer(glb)
	f.close()
	var m := {"format": "webspace/1", "title": "Room", "scene": {"url": "scene.glb"}, "spawn": "lobby"}
	f = FileAccess.open(dir.path_join("space.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(m))
	f.close()
	_port = _free_port()
	_wsd_pid = OS.create_process(bin, ["serve", "-dir", _data, "-listen", "127.0.0.1:%d" % _port])
	# Wait until it answers.
	for i in 100:
		var c := StreamPeerTCP.new()
		if c.connect_to_host("127.0.0.1", _port) == OK:
			for j in 10:
				c.poll()
				if c.get_status() == StreamPeerTCP.STATUS_CONNECTED:
					c.disconnect_from_host()
					return
				OS.delay_msec(10)
		OS.delay_msec(50)


func after_all() -> void:
	if _wsd_pid > 0:
		OS.kill(_wsd_pid)
	if _data != "":
		_remove_dir(_data)


func before_each() -> void:
	_store_path = OS.get_cache_dir().path_join("webspace-gut-id-%d/seeds.cfg" % Time.get_ticks_usec())


func after_each() -> void:
	_remove_dir(_store_path.get_base_dir())


# --- identity ---------------------------------------------------------------


func test_identity_is_per_origin_and_persists() -> void:
	var store := IdentityStore.new(_store_path)
	var a := store.seed_for("https://a.example.org/plaza/space.json")
	assert_eq(a.size(), 32)
	assert_eq(store.seed_for("https://A.example.org:443/other"), a, "same origin, same seed")
	var b := store.seed_for("https://b.example.org/plaza")
	assert_ne(a, b, "another origin gets another identity")
	assert_ne(store.seed_for("https://a.example.org:8443/"), a, "port is part of the origin")

	var again := IdentityStore.new(_store_path)
	assert_eq(again.seed_for("https://a.example.org/x"), a, "survives a restart")
	assert_eq(again.origins().size(), 3)
	again.forget("https://a.example.org/")
	assert_ne(IdentityStore.new(_store_path).seed_for("https://a.example.org/"), a, "forget makes a new person")
	assert_eq(store.seed_for("not a url"), PackedByteArray())


func test_public_key_comes_from_the_seed() -> void:
	if not ClassDB.class_exists("RoomConnection"):
		pending("GDExtension not loaded")
		return
	var store := IdentityStore.new(_store_path)
	var seed := store.seed_for("https://a.example.org/")
	var key: String = ClassDB.class_call_static("RoomConnection", "public_key_of", seed)
	assert_eq(key.length(), 43, "32 bytes, base64url without padding")
	assert_eq(ClassDB.class_call_static("RoomConnection", "public_key_of", seed), key)


func test_space_path_from_manifest_url() -> void:
	if not ClassDB.class_exists("WebspaceUrl"):
		pending("GDExtension not loaded")
		return
	assert_eq(PresenceSync.space_path("https://h.example/plaza/space.json"), "/plaza")
	assert_eq(PresenceSync.space_path("https://h.example/a/b/space.json"), "/a/b")
	assert_eq(PresenceSync.space_path("https://h.example/space.json"), "/")
	assert_eq(PresenceSync.space_path(""), "")


func test_single_player_spaces_do_not_join() -> void:
	var p := _presence(_avatar())
	assert_false(p.join({"url": "https://h.example/plaza/space.json", "realtime_session": ""}))
	assert_null(p.room)


# --- rooms (real wsd) -------------------------------------------------------


func test_two_people_see_each_other_and_chat() -> void:
	if _wsd_pid <= 0:
		pending("set WSD_BIN to run room tests against a real wsd")
		return
	var ada := _avatar()
	var bo := _avatar()
	ada.global_position = Vector3(1, 0, 0)
	bo.global_position = Vector3(-1, 0, 0)
	var pa := _presence(ada, "Ada")
	var pb := _presence(bo, "Bo")
	var manifest := _manifest()
	assert_true(pa.join(manifest))
	assert_true(pb.join(manifest))
	await _until(func() -> bool: return pa.state == "joined" and pb.state == "joined", 10.0)
	assert_eq(pa.state, "joined")
	assert_eq(pb.state, "joined")
	await _until(func() -> bool: return pa.people.users().size() == 2 and pb.people.users().size() == 2, 5.0)
	assert_eq(pb.people.user_name(pa.your_id), "Ada")
	# Both read the room's clock (the sky's shared hour): here the same machine's.
	assert_gt(pa.room.get_server_time_ms(), 0)
	assert_almost_eq(pa.now_unix(), Time.get_unix_time_from_system(), 2.0)
	assert_almost_eq(pa.now_unix(), pb.now_unix(), 0.5)

	# Bo sees Ada, interpolated towards where she walks.
	await _until(func() -> bool: return pb.people.remote(pa.your_id) != null, 5.0)
	var seen := pb.people.remote(pa.your_id)
	assert_not_null(seen, "a RemoteAvatar for Ada")
	if seen == null:
		return
	assert_eq(seen.name_tag.text, "Ada")
	ada.teleport(Transform3D(Basis(), Vector3(3, 0, 2)))
	await _until(func() -> bool: return seen.position.distance_to(Vector3(3, 0, 2)) < 0.05, 5.0)
	assert_almost_eq(seen.position.distance_to(Vector3(3, 0, 2)), 0.0, 0.05)

	# Chat, with a bubble over the speaker.
	watch_signals(pb)
	pa.send_chat("hello bo")
	await _until(func() -> bool: return get_signal_emit_count(pb, "chat_received") > 0, 5.0)
	assert_signal_emitted_with_parameters(pb, "chat_received", [pa.your_id, "Ada", "hello bo"])
	assert_true(seen.bubble.visible)
	assert_eq(seen.bubble.label.text, "hello bo")

	# Muted people's messages are dropped.
	pb.people.mute(pa.your_id)
	assert_true(pb.people.is_muted(pa.your_id))
	pa.send_chat("muted")
	pa.send_chat("x")  # 2/s limit: still within the burst
	for i in 30:
		await get_tree().process_frame
	await get_tree().create_timer(0.5).timeout
	assert_eq(get_signal_emit_count(pb, "chat_received"), 1)

	# Leaving removes the avatar on the other side.
	var ada_id := pa.your_id
	pa.leave()
	await _until(func() -> bool: return pb.people.remote(ada_id) == null, 5.0)
	assert_null(pb.people.remote(ada_id))
	assert_eq(pb.people.users().size(), 1)


func test_chat_panel_shows_messages() -> void:
	if _wsd_pid <= 0:
		pending("set WSD_BIN to run room tests against a real wsd")
		return
	var pa := _presence(_avatar(), "Ada")
	var pb := _presence(_avatar(), "Bo")
	var panel := ChatPanel.new()
	panel.presence = pb
	add_child_autofree(panel)
	assert_true(pa.join(_manifest()) and pb.join(_manifest()))
	await _until(func() -> bool: return pa.state == "joined" and pb.state == "joined", 10.0)
	assert_true(panel.visible, "shown once in a room")
	pa.send_chat("hi")
	await _until(func() -> bool: return panel.log_box.get_child_count() > 0, 5.0)
	assert_eq(ChatLine.text_of(panel.log_box.get_child(0)), "Ada: hi")

	# Your own message shows once: from the room's echo, not also locally.
	var own := ChatPanel.new()
	own.presence = pa
	add_child_autofree(own)
	own._on_submit("me too")
	var mine := func() -> int:
		return own.log_box.get_children().filter(func(l: Control) -> bool: return ChatLine.text_of(l) == "Ada: me too").size()
	await _until(func() -> bool: return mine.call() > 0, 5.0)
	for i in 20:
		await get_tree().process_frame
	assert_eq(mine.call(), 1, "shown once")
	assert_eq(panel.people_chip.text, "● 2 here")
	pb.leave()
	assert_false(panel.visible, "hidden after leaving")


func test_room_is_left_in_the_background_and_joined_on_return() -> void:
	if _wsd_pid <= 0:
		pending("set WSD_BIN to run room tests against a real wsd")
		return
	var pa := _presence(_avatar(), "Ada")
	var pb := _presence(_avatar(), "Bo")
	assert_true(pa.join(_manifest()) and pb.join(_manifest()))
	await _until(func() -> bool: return pa.state == "joined" and pb.state == "joined" and pb.people.users().size() == 2, 10.0)
	var first: RefCounted = pa.room
	pa.room.pause(0)  # PresenceSync.on_paused() with no grace
	await _until(func() -> bool: return not first.is_running(), 5.0)
	await _until(func() -> bool: return pb.people.users().size() == 1, 5.0)
	assert_eq(pb.people.users().size(), 1, "the others see Ada leave instead of freezing")
	watch_signals(pa)
	pa.on_resumed()
	assert_signal_emitted_with_parameters(pa, "problem", ["connection_lost", "Reconnecting after the app was in the background"])
	await _until(func() -> bool: return pa.state == "joined" and pb.people.users().size() == 2, 10.0)
	assert_eq(pa.state, "joined", "back in the room")
	assert_ne(pa.room, first, "a new connection")
	# A short pause is forgiven.
	pa.on_paused()
	pa.on_resumed()
	assert_eq(pa.state, "joined")
	assert_false(pa.room.resume(), "nothing was left")
	pa.leave()
	pb.leave()


# --- helpers ----------------------------------------------------------------


func _manifest() -> Dictionary:
	var base := "http://127.0.0.1:%d" % _port
	return {"url": base + "/room/space.json", "realtime_session": base + "/api/session"}


func _avatar() -> AvatarController:
	var a := AvatarController.new()
	a.process_mode = Node.PROCESS_MODE_DISABLED  # posed by the test, not physics
	add_child_autofree(a)
	return a


func _presence(avatar: AvatarController, who := "Guest") -> PresenceSync:
	var p := PresenceSync.new()
	p.identity = IdentityStore.new(_store_path.get_base_dir().path_join("%s-%d.cfg" % [who, randi()]))
	p.display_name = who
	add_child_autofree(p)
	p.track(avatar)
	return p


func _until(cond: Callable, seconds: float) -> void:
	var end := Time.get_ticks_msec() + int(seconds * 1000)
	while not cond.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame


static func _free_port() -> int:
	return FreePorts.pick(18900)


static func _remove_dir(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	for sub in d.get_directories():
		_remove_dir(path.path_join(sub))
	DirAccess.remove_absolute(path)


## Review U3: a name two people use gets each one's key tag, in any case;
## a unique name stays as it is. Tags are stable and differ by key.
func test_same_names_get_key_tags() -> void:
	var users := [{id = 1, name = "Ada", key = "k1"}, {id = 2, name = " ada", key = "k2"}, {id = 3, name = "Bo", key = "k3"}]
	var shown := PersonNames.shown(users)
	assert_eq(shown[3], "Bo")
	assert_eq(shown[1], "Ada " + PersonNames.key_tag("k1"))
	assert_eq(shown[2], " ada " + PersonNames.key_tag("k2"))
	assert_ne(PersonNames.key_tag("k1"), PersonNames.key_tag("k2"))
	assert_eq(PersonNames.key_tag("k1"), PersonNames.key_tag("k1"))
	assert_eq(PersonNames.key_tag("k1").length(), 1 + PersonNames.TAG_CHARS)
	var chat := ChatModel.new()
	chat.set_people(users)
	var by_id := {}
	for p: Dictionary in chat.people:
		by_id[int(p.id)] = p.shown
	assert_eq(by_id[1], shown[1], "the people list shows the tagged name")
	assert_eq(by_id[3], "Bo")


func test_presence_pause_and_resume_need_a_room() -> void:
	var p := PresenceSync.new()
	add_child_autofree(p)
	p.on_paused()  # no room: nothing to do
	p.on_resumed()
	assert_eq(p.state, "idle")
