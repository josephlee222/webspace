extends GutTest
## v0.3 M16-B: closed portals (logic.json portals + portal_state), portal
## sounds (built-in loops for the nearest three, enter sounds) and the
## transition curtain (fade, iris, warp, white, ink; Reduce motion fades).

const LOGIC := {
	"format": LogicDef.FORMAT,
	"portals": {"gallery": {"node": "ToGallery"}, "quiz": {"active": false}},
}

var _saved_reduce := false


func before_each() -> void:
	_saved_reduce = Motion.reduce_motion
	Motion.reduce_motion = false


func after_each() -> void:
	Motion.reduce_motion = _saved_reduce


func test_logic_def_reads_portals() -> void:
	var d := LogicDef.parse(JSON.stringify(LOGIC))
	assert_eq(d.portals.gallery, {node = "ToGallery", active = true})
	assert_eq(d.portals.quiz, {node = "quiz", active = false}, "the node defaults to the name")
	var odd := LogicDef.parse(JSON.stringify({"format": LogicDef.FORMAT, "portals": {"long": {"node": "x".repeat(200)}}}))
	assert_false(odd.portals.has("long"))


func test_room_opens_and_closes_portals() -> void:
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	var seen := {}
	logic.portal_changed.connect(func(node: String, active: bool) -> void: seen[node] = active)
	logic.handle({"type": "logic", "full": true, "portals": {"gallery": false}})
	assert_eq(seen, {}, "nothing to tell before logic.json is in")
	logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	assert_eq(seen, {"ToGallery": false, "quiz": false}, "the room's word, else logic.json's")
	logic.handle({"type": "logic", "portals": {"quiz": true}})
	assert_true(seen.quiz)
	logic.handle({"type": "logic", "full": true})
	assert_eq(seen, {"ToGallery": true, "quiz": false}, "a full state starts again from logic.json")


func test_closed_portal_refuses_and_dims() -> void:
	var holder := Node3D.new()
	holder.name = "ToGallery"
	add_child_autofree(holder)
	var p := Portal.create("../gallery", OmiLinkExtension.DEFAULT_SIZE, "", PortalStyle.parse(
		{"frame": "ring", "surface": "swirl", "particles": "sparkles", "label": "Gallery", "color": "#5b9cff"}))
	holder.add_child(p)
	p.target = "https://example.org/gallery"  # SpaceRuntime resolves it when the scene loads
	var plain_holder := Node3D.new()
	plain_holder.name = "Plain"
	add_child_autofree(plain_holder)
	var plain := Portal.create("../x", OmiLinkExtension.DEFAULT_SIZE)
	plain_holder.add_child(plain)
	var portals := SpacePortals.new()
	add_child_autofree(portals)
	portals.add(holder)
	portals.add(plain_holder)
	portals.set_active("Plain", false)
	assert_false(plain.active)
	assert_false(plain.get_node("PortalSurface").visible, "a plain closed portal hides its pane")
	portals.set_active("ToGallery", false)
	var look := p.get_node("Look") as PortalLook
	assert_false(p.active)
	assert_false(look.surface.visible)
	assert_null(look.particles, "no particles while closed")
	assert_lt(look.label.modulate.a, 1.0)
	assert_false((look.frame.material_override as StandardMaterial3D).emission_enabled, "a closed ring stops glowing")
	var refused := []
	var entered := []
	p.avatar_refused.connect(func(x: Portal) -> void: refused.append(x))
	p.avatar_entered.connect(func(x: Portal) -> void: entered.append(x))
	var body := AvatarController.new()
	p._on_body_entered(body)
	assert_eq(refused, [p])
	assert_eq(entered, [])
	portals.set_active("ToGallery", true)
	assert_true(look.surface.visible)
	assert_not_null(look.particles)
	p._on_body_entered(body)
	assert_eq(entered, [p])
	body.free()
	# A chunk loaded while its portal is closed comes in closed.
	portals.set_active("Later", false)
	var later := Node3D.new()
	later.name = "Later"
	add_child_autofree(later)
	later.add_child(Portal.create("../y", OmiLinkExtension.DEFAULT_SIZE))
	portals.add(later)
	assert_false((later.get_child(0) as Portal).active)


func test_built_in_sounds() -> void:
	for name in PortalSynth.LOOPS + PortalSynth.SHOTS:
		var w := PortalSynth.make(name)
		assert_not_null(w, name)
		assert_gt(w.data.size(), 2000, name)
		assert_eq(w.loop_mode != AudioStreamWAV.LOOP_DISABLED, name in PortalSynth.LOOPS, name + " loops")
		assert_same(PortalSynth.make(name), w, "made once")
	assert_null(PortalSynth.make("door.ogg"))
	for name in Contract.PORTAL_SOUNDS + Contract.PORTAL_ENTER_SOUNDS:
		assert_true(name == "none" or PortalSynth.knows(name), "every built-in name has a sound: " + name)


func test_only_the_nearest_three_loops_play() -> void:
	var sounds := PortalSounds.new()
	add_child_autofree(sounds)
	var list: Array[Portal] = []
	for i in 6:
		var p := Portal.create("../x%d" % i, OmiLinkExtension.DEFAULT_SIZE, "", PortalStyle.parse({"sound": "hum"}))
		add_child_autofree(p)
		p.position = Vector3(i * 3.0, 0, 0)
		list.append(p)
	list[1].active = false
	var near := PortalSounds.nearest(list, Vector3.ZERO)
	assert_eq(near, [list[0], list[2], list[3]], "open portals, nearest first, three at most")
	assert_eq(PortalSounds.nearest(list, Vector3(-PortalSounds.RANGE, 0, 0)), [], "none in range")
	for p in list:
		sounds.add(p)
	assert_eq(sounds.sources.size(), 6)
	await _until(func() -> bool: return sounds.streams.has("hum"), 10.0)
	sounds.pick(Vector3.ZERO)
	var playing := sounds.get_children().filter(func(n: Node) -> bool:
		return n is AudioStreamPlayer3D and (n as AudioStreamPlayer3D).stream != null)
	assert_eq(playing.size(), PortalSounds.NEAREST)
	sounds.clear()
	assert_eq(sounds.sources.size(), 0)
	assert_true(sounds.streams.has("hum"), "built-ins outlive the space")


func test_enter_sound_plays_on_the_way_through() -> void:
	var sounds := PortalSounds.new()
	add_child_autofree(sounds)
	var p := Portal.create("../x", OmiLinkExtension.DEFAULT_SIZE, "", PortalStyle.parse({"enter_sound": "bell"}))
	add_child_autofree(p)
	sounds.add(p)
	assert_eq(sounds.sources.size(), 0, "no loop asked for")
	await _until(func() -> bool: return sounds.streams.has("bell"), 10.0)
	sounds.entered(p)
	assert_same((sounds.get_node("Enter") as AudioStreamPlayer).stream, sounds.streams.bell)


func test_curtain_kinds_and_reduce_motion() -> void:
	var c := TransitionCurtain.new()
	add_child_autofree(c)
	assert_false(c.visible)
	c.use("iris", Color.RED)
	assert_eq(c.playing_kind(), "iris")
	c.close(0.05)
	assert_true(c.is_closing())
	await _until(func() -> bool: return c.cover >= 1.0, 2.0)
	assert_eq(c.cover, 1.0)
	assert_eq((c.material as ShaderMaterial).get_shader_parameter(&"kind"), TransitionCurtain.KINDS.find("iris"))
	c.open(0.05)
	await _until(func() -> bool: return not c.visible, 2.0)
	assert_false(c.visible)
	assert_eq(c.kind, "fade", "back to fading once open")
	c.use("hoop")
	assert_eq(c.kind, "fade", "unknown kinds fade")
	c.use("warp")
	Motion.reduce_motion = true
	assert_eq(c.playing_kind(), "fade", "Reduce motion fades")
	c.close_now()
	assert_eq(c.cover, 1.0)
	assert_eq((c.material as ShaderMaterial).get_shader_parameter(&"kind"), 0)


func test_portal_card_takes_the_style_colour() -> void:
	var m := PortalModel.new()
	var runtime := SpaceRuntime.new()
	add_child_autofree(runtime)
	m.attach(runtime)
	m.delay = 3.0
	var p := Portal.create("https://example.org/garden", OmiLinkExtension.DEFAULT_SIZE, "", PortalStyle.parse({"color": "#ff8800"}))
	add_child_autofree(p)
	m._on_entered(p)
	assert_eq(m.tint, Color.html("#ff8800"))
	assert_eq(m.accent, Color.html("#ff8800"))
	m.close()
	var plain := Portal.create("https://example.org/garden", OmiLinkExtension.DEFAULT_SIZE)
	add_child_autofree(plain)
	m._on_entered(plain)
	assert_eq(m.accent.a, 0.0, "a plain portal keeps the app's accent")
	m.close()


func _until(done: Callable, timeout_s: float) -> void:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while not done.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
