extends GutTest
## v0.3 M16-A: portal styles. PortalStyle reads ws:portal_style with
## fallbacks and matches the schema; frames are voxel meshes around the
## opening; PortalLook draws frame, surface, particles by tier and label;
## SpacePortals dresses loaded spaces, fetches textures and plays the
## arrive effect.

const TinyHttpServer := preload("res://tests/helpers/tiny_http_server.gd")
const GlbBuilder := preload("res://tests/helpers/glb_builder.gd")
const SCHEMA := "res://../docs/schemas/portal-style.schema.json"
const FULL := {
	"frame": "arch", "surface": "swirl", "particles": "sparkles", "color": "#b48cff", "label": "Gallery",
	"arrive": "sparkle", "transition": "warp", "sound": "chimes", "enter_sound": "whoosh",
}

var _saved_reduce := false


func before_each() -> void:
	_saved_reduce = Motion.reduce_motion
	Motion.reduce_motion = false


func after_each() -> void:
	Motion.reduce_motion = _saved_reduce


func test_style_reads_known_values_and_drops_the_rest() -> void:
	var s := PortalStyle.parse(FULL)
	assert_eq([s.frame, s.surface, s.particles, s.arrive, s.transition], ["arch", "swirl", "sparkles", "sparkle", "warp"])
	assert_eq([s.sound, s.enter_sound, s.label], ["chimes", "whoosh", "Gallery"])
	assert_true(s.has_color)
	assert_eq(s.color, Color.html("#b48cff"))
	assert_false(s.is_plain())
	var odd := PortalStyle.parse({
		"frame": "hoop", "surface": 3, "color": "purple", "particles": "fireworks", "label": "  x  ",
		"texture": "../secret.png", "scroll": [9, -9], "sound": "loop.wav", "enter_sound": "sfx/door.ogg",
		"future": true,
	})
	assert_eq([odd.frame, odd.surface, odd.particles, odd.texture], ["", "", "", ""], "unknown values fall back")
	assert_false(odd.has_color)
	assert_eq(odd.color, PortalStyle.DEFAULT_COLOR)
	assert_eq(odd.label, "x")
	assert_eq(odd.scroll, Vector2(Contract.MAX_PORTAL_SCROLL, -Contract.MAX_PORTAL_SCROLL))
	assert_eq([odd.sound, odd.enter_sound], ["", "sfx/door.ogg"], "a sound is built in or an .ogg in the folder")
	assert_null(PortalStyle.parse("arch"))
	assert_eq(PortalStyle.parse('{"frame": "ring"}').frame, "ring", "JSON text works (Blender custom properties)")
	assert_true(PortalStyle.parse({}).is_plain())
	assert_eq(PortalStyle.parse({"label": "x".repeat(60)}).label.length(), Contract.MAX_PORTAL_LABEL)


func test_texture_paths_stay_in_the_space_folder() -> void:
	for good in ["door.png", "pictures/door.jpg", "a/../b.ktx2"]:
		assert_eq(PortalStyle.parse({"texture": good}).texture, good, good)
	for bad in ["/etc/door.png", "../door.png", "a/../../door.png", "https://x.org/door.png", "c:\\door.png", "door.gif"]:
		assert_eq(PortalStyle.parse({"texture": bad}).texture, "", bad)


func test_lists_match_the_schema() -> void:
	var text := FileAccess.get_file_as_string(ProjectSettings.globalize_path(SCHEMA))
	assert_ne(text, "", "schema readable")
	var props: Dictionary = JSON.parse_string(text).properties
	var keys := props.keys()
	keys.sort()
	assert_eq(keys, PortalStyle.KEYS)
	assert_eq(props.frame.enum, Contract.PORTAL_FRAMES)
	assert_eq(props.surface.enum, Contract.PORTAL_SURFACES)
	assert_eq(props.particles.enum, Contract.PORTAL_PARTICLES)
	assert_eq(props.transition.enum, Contract.PORTAL_TRANSITIONS)
	assert_eq(props.arrive.enum, Contract.PORTAL_ARRIVES)
	assert_eq(int(props.label.maxLength), Contract.MAX_PORTAL_LABEL)
	assert_eq(props.scroll.items.maximum, Contract.MAX_PORTAL_SCROLL)


func test_frames_surround_the_opening() -> void:
	var opening := Vector2(1.6, 2.4)
	for kind in ["arch", "ring", "door", "gate"]:
		var cells := PortalFrames.cells_of(kind, opening)
		assert_gt(cells.size(), 50, kind)
		var lift := PortalFrames.lift_of(kind)
		for c: Vector3i in cells:
			var p := (Vector2(c.x, c.y) + Vector2(0.5, 0.5)) * PortalFrames.VOXEL
			# Nothing stands in the middle of the opening.
			var inside := absf(p.x) < opening.x * 0.3 and p.y > lift + opening.y * 0.25 and p.y < lift + opening.y * 0.75
			assert_false(inside, "%s: cube %s in the opening" % [kind, c])
			assert_true(cells.has(Vector3i(-c.x - 1, c.y, c.z)), "%s is symmetric" % kind)
		var top := 0.0
		for c: Vector3i in cells:
			top = maxf(top, (c.y + 1) * PortalFrames.VOXEL)
		assert_almost_eq(top, PortalFrames.top_of(kind, opening), PortalFrames.VOXEL, kind + " top")
	var m := PortalFrames.mesh("arch", opening)
	assert_not_null(m)
	assert_same(PortalFrames.mesh("arch", opening), m, "meshes are cached")
	assert_null(PortalFrames.mesh("none", opening))
	assert_null(PortalFrames.mesh("hoop", opening))


func test_look_draws_by_tier_and_motion() -> void:
	var p := _portal(FULL)
	assert_null(p.get_node_or_null("PortalSurface"), "a styled surface replaces the plain pane")
	var look := PortalLook.dress(p, QualityManager.Tier.MID, false)
	assert_not_null(look.frame)
	assert_not_null(look.surface)
	assert_eq(look.label.text, "Gallery")
	assert_gt(look.label.position.y, p.size.y)
	assert_eq(_amount(look), PortalLook.PARTICLE_COUNT[QualityManager.Tier.MID])
	look.set_tier(QualityManager.Tier.HIGH)
	assert_eq(_amount(look), PortalLook.PARTICLE_COUNT[QualityManager.Tier.HIGH])
	look.set_tier(QualityManager.Tier.LOW)
	assert_null(look.particles, "no particles on Low")
	look.set_tier(QualityManager.Tier.MID)
	look.set_still(true)
	assert_null(look.particles, "Reduce motion stops particles")
	var mat := look.surface.material_override as ShaderMaterial
	assert_eq(mat.get_shader_parameter(&"speed"), 0.0, "and holds the surface still")
	assert_eq(mat.get_shader_parameter(&"shape"), 1, "an arch surface is arch-shaped")
	look.set_still(false)
	assert_eq(mat.get_shader_parameter(&"speed"), 1.0)
	look.set_picture(ImageTexture.create_from_image(Image.create(4, 4, false, Image.FORMAT_RGB8)))
	assert_eq(mat.get_shader_parameter(&"preset"), PortalLook.PICTURE)
	assert_true(mat.get_shader_parameter(&"has_picture"))


func test_plain_and_partial_styles() -> void:
	var plain := _portal({"transition": "iris"})
	assert_null(PortalLook.dress(plain, QualityManager.Tier.HIGH, false), "nothing to draw: the plain pane stays")
	assert_not_null(plain.get_node_or_null("PortalSurface"))
	var unstyled := _portal(null)
	assert_null(PortalLook.dress(unstyled, QualityManager.Tier.HIGH, false))
	var framed := _portal({"frame": "ring", "surface": "none", "color": "#5b9cff"})
	var look := PortalLook.dress(framed, QualityManager.Tier.HIGH, false)
	assert_null(framed.get_node_or_null("PortalSurface"), "surface none means none")
	assert_null(look.surface)
	assert_true((look.frame.material_override as StandardMaterial3D).emission_enabled, "rings glow")


func test_space_portals_dress_fetch_and_arrive() -> void:
	var srv := TinyHttpServer.new()
	assert_true(srv.start())
	var png := Image.create(8, 8, false, Image.FORMAT_RGB8).save_png_to_buffer()
	var scene := GlbBuilder.space({"lobby": [0, 0, 0], "fountain": [5, 0, 5]}, [
		{"name": "ToFountain", "uri": "#fountain", "at": [3, 0, 0],
			"style": {"frame": "door", "texture": "pictures/door.png", "arrive": "ring", "color": "#ffd27a"}},
		{"name": "ToGallery", "uri": "../gallery", "at": [0, 0, -6], "style": {"surface": "preview"}},
		{"name": "Plain", "uri": "../x", "at": [6, 0, 0]},
	])
	srv.add_space("/plaza", "Plaza", scene, "lobby")
	srv.routes["/plaza/pictures/door.png"] = png
	var cache := OS.get_cache_dir().path_join("webspace-gut-portal-style-%d" % Time.get_ticks_usec())
	var runtime := SpaceRuntime.new()
	runtime.cache_dir = cache
	add_child_autofree(runtime)
	var qm := QualityManager.new()
	qm.target_viewport = SubViewport.new()
	add_child_autofree(qm.target_viewport)
	add_child_autofree(qm)
	qm.set_process(false)
	qm.setup(QualityManager.Tier.MID)
	var portals := SpacePortals.new()
	add_child_autofree(portals)
	portals.attach(runtime, qm)
	var visited := {}
	portals.thumbnail_lookup = func(address: String) -> String:
		visited[address] = true
		return ""
	runtime.open(srv.url("/plaza"))
	await _until(srv, func() -> bool: return runtime.state == SpaceRuntime.State.READY)
	assert_eq(portals.looks.size(), 2, "the plain portal gets no look")
	assert_true(visited.has(srv.url("/gallery")), "preview surfaces ask for a picture of their target")
	var door := _look_of(runtime, "ToFountain")
	assert_eq(door.picture_key, srv.url("/plaza/pictures/door.png"), "textures resolve next to the scene")
	var mat := door.surface.material_override as ShaderMaterial
	await _until(srv, func() -> bool: return mat.get_shader_parameter(&"has_picture") == true)
	assert_true(mat.get_shader_parameter(&"has_picture"), "the texture came through the asset cache")
	qm.setup(QualityManager.Tier.HIGH)
	assert_eq(portals.tier, QualityManager.Tier.HIGH)
	Motion.reduce_motion = true
	assert_true(portals.still, "Reduce motion reaches the looks")
	Motion.reduce_motion = false
	runtime.open_portal(door.get_parent())
	var arrive := portals.get_node_or_null("Arrive") as ArriveEffect
	assert_not_null(arrive, "the arrive effect plays where you come out")
	assert_eq(arrive.kind, "ring")
	assert_almost_eq(arrive.global_position.x, 5.0, 0.01)
	runtime.open_portal(_look_of(runtime, "ToGallery").get_parent())
	assert_eq(portals.get_children().filter(func(n: Node) -> bool: return n is ArriveEffect).size(), 1,
		"a portal without an arrive effect plays none")
	srv.stop()
	runtime.free()
	_remove_dir(cache)


func _portal(style: Variant) -> Portal:
	var holder := Node3D.new()
	add_child_autofree(holder)
	var p := Portal.create("../x", OmiLinkExtension.DEFAULT_SIZE, "", PortalStyle.parse(style))
	holder.add_child(p)
	return p


func _amount(look: PortalLook) -> int:
	return look.particles.get(&"amount") if look.particles else 0


func _look_of(runtime: SpaceRuntime, node_name: String) -> PortalLook:
	return runtime.current_root.find_child(node_name, true, false).get_node("Portal/Look")


func _until(srv: TinyHttpServer, done: Callable, timeout_ms := 20000) -> void:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not done.call() and Time.get_ticks_msec() < deadline:
		srv.poll()
		await get_tree().process_frame


func _remove_dir(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_remove_dir(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)
