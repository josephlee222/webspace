extends GutTest
## v0.2 M9.3, M9.5, M9.6: importing avatar files (AvatarImporter,
## AvatarLibrary), the import page (AvatarImportScreen) and wearing one.
## Uses the generated test avatars (tools/gltfgen/avatar_fixtures.py).

const FIXTURES := "res://tests/fixtures/avatars/"

var _dir := ""
var _old_dir := ""


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-avatars-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	Settings.open(_dir.path_join("settings.cfg"))
	_old_dir = AvatarLibrary.dir
	AvatarLibrary.dir = _dir.path_join("avatars")
	AvatarLibrary.clear_cache()
	Motion.reduce_motion = true


func after_each() -> void:
	Router.reset()
	for id in AvatarLibrary.ids():
		AvatarLibrary.remove(id)
	AvatarLibrary.dir = _old_dir
	AvatarLibrary.clear_cache()
	FilePicker.chooser = Callable()
	Motion.reduce_motion = false


func _bytes(file: String) -> PackedByteArray:
	var b := FileAccess.get_file_as_bytes(FIXTURES + file)
	assert_gt(b.size(), 0, "%s generated (python tools/build.py assets)" % file)
	return b


func _import(file: String) -> AvatarImporter.Result:
	return await AvatarImporter.new().import_bytes(_bytes(file), file)


func test_a_vrm_is_stored_by_hash_and_builds() -> void:
	var r := await _import("vrm1.vrm")
	assert_true(r.ok, r.error)
	assert_eq(r.id.length(), 64)
	assert_eq(AvatarLibrary.ids(), PackedStringArray([r.id]))
	assert_eq(AvatarLibrary.title(r.id), "Test VRM 1", "the file's own title")
	assert_eq(AvatarLibrary.meta(r.id).format, "vrm1")
	assert_not_null(AvatarLibrary.cached(r.id), "built once at import")
	var again := await _import("vrm1.vrm")
	assert_eq(again.id, r.id, "the same file is stored once")
	assert_eq(AvatarLibrary.ids().size(), 1)


func test_files_that_cant_be_avatars_say_why_and_leave_nothing() -> void:
	var cases := {"unrigged.glb": "no_rig", "big.glb": "over_budget"}
	for file: String in cases:
		var r := await _import(file)
		assert_false(r.ok, file)
		assert_eq(r.error, cases[file], file)
		assert_true(ErrorCatalog.has("avatar_" + r.error), "%s has words" % r.error)
	var junk := await AvatarImporter.new().import_bytes("not a model".to_utf8_buffer(), "notes.txt")
	assert_eq(junk.error, "not_avatar")
	assert_eq(AvatarLibrary.ids().size(), 0, "nothing stored")


func test_over_budget_lines_name_what_is_over() -> void:
	var r := await _import("big.glb")
	var lines := AvatarImportModel.lines(r.info.measures)
	var over := lines.filter(func(l: Dictionary) -> bool: return not l.ok).map(func(l: Dictionary) -> String: return l.label)
	assert_true("Triangles" in over)
	assert_true("Materials" in over)
	assert_true("Textures" in over)
	assert_true("Largest texture" in over)
	assert_false("Bones" in over)
	var tris: Dictionary = lines.filter(func(l: Dictionary) -> bool: return l.label == "Triangles")[0]
	assert_string_contains(tris.value, " of 32 000")


func test_wearing_an_imported_avatar_and_deleting_it() -> void:
	var r := await _import("mixamo.glb")
	assert_true(r.ok, r.error)
	var model := AvatarImportModel.new()
	await model.show(r.id)
	assert_eq(model.step, AvatarImportModel.Step.DONE)
	model.use()
	assert_eq(Settings.get_value(UserSettings.AVATAR), "custom:" + r.id)
	assert_true(model.in_use())
	model.rename("Me")
	assert_eq(AvatarLibrary.title(r.id), "Me")
	model.remove()
	assert_eq(Settings.get_value(UserSettings.AVATAR), String(AvatarCatalog.DEFAULT), "back to a built-in")
	assert_false(AvatarLibrary.has(r.id))


func test_an_imported_avatar_drives_the_avatar_controller() -> void:
	var r := await _import("vrm0.vrm")
	var avatar := AvatarController.new()
	add_child_autofree(avatar)
	avatar.set_physics_process(false)
	assert_eq(avatar.set_model(AvatarLibrary.cached(r.id)), OK, "the shared animator takes it")
	await wait_process_frames(2)
	avatar.animator.apply_state(AvatarController.State.WALK, 1.6)
	await wait_process_frames(2)
	assert_eq(avatar.animator.current_node(), &"locomotion")


func _host() -> Control:
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 800)
	vp.disable_3d = false
	add_child_autofree(vp)
	var host := Control.new()
	host.size = Vector2(1280, 800)
	vp.add_child(host)
	Router.mount(host)
	return host


func test_the_page_picks_imports_and_shows_the_budget() -> void:
	_host()
	FilePicker.chooser = func(_title: String, _ext: PackedStringArray) -> String:
		return ProjectSettings.globalize_path(FIXTURES + "vrm1.vrm")
	var screen := Router.open(&"avatar_import", {pick = true}) as AvatarImportScreen
	await wait_until(func() -> bool: return screen.model.step == AvatarImportModel.Step.DONE, 20.0)
	await wait_process_frames(2)
	assert_true(screen.use_button.visible)
	assert_eq(screen.name_field.text, "Test VRM 1")
	assert_eq(screen.checks_box.get_child_count(), AvatarImportModel.MEASURES.size())
	for row: CheckRow in screen.checks_box.get_children():
		assert_true(row.ok, row.label.text)
	assert_not_null(screen.preview.model(), "the avatar turns in the preview")
	screen.use_button.pressed.emit()
	await wait_process_frames(1)
	assert_eq(Settings.get_value(UserSettings.AVATAR), "custom:" + screen.model.id)
	assert_true(screen.use_button.disabled, "worn")


func test_the_page_shows_why_a_file_was_refused() -> void:
	_host()
	FilePicker.chooser = func(_title: String, _ext: PackedStringArray) -> String:
		return ProjectSettings.globalize_path(FIXTURES + "big.glb")
	var screen := Router.open(&"avatar_import", {pick = true}) as AvatarImportScreen
	await wait_until(func() -> bool: return screen.model.step == AvatarImportModel.Step.FAILED, 20.0)
	await wait_process_frames(1)
	assert_true(screen.problem.visible)
	assert_eq(screen.problem_title.text, ErrorCatalog.ENTRIES.avatar_over_budget.title)
	assert_true(screen.choose_button.visible, "another file can be picked")
	assert_false(screen.use_button.visible)


func test_cancelling_the_picker_closes_the_page() -> void:
	_host()
	FilePicker.chooser = func(_title: String, _ext: PackedStringArray) -> String:
		return ""
	Router.open(&"avatar_import", {pick = true})
	await wait_process_frames(3)
	assert_false(Router.is_open(&"avatar_import"))


func test_settings_lists_imported_avatars_with_an_import_tile() -> void:
	var r := await _import("vrm1.vrm")
	_host()
	var settings := Router.open(&"settings", {section = "you"}) as SettingsScreen
	await wait_process_frames(2)
	var grid := settings.rows[UserSettings.AVATAR] as TileGrid
	assert_eq(grid.tiles().size(), AvatarCatalog.names().size() + 1)
	var tile := grid.tile(StringName("custom:" + r.id))
	assert_not_null(tile)
	assert_true(tile.tag.visible, "tagged Imported")
	assert_not_null(grid.add_button, "Import tile")
	var about := settings.find_child("AboutAvatar", true, false) as ListRow
	assert_false(about.visible, "only for an imported avatar")
	grid.choose(tile.id)
	assert_true(about.visible)
	assert_eq(Settings.get_value(UserSettings.AVATAR), "custom:" + r.id)


func test_bones_are_listed_when_a_rig_is_not_humanoid() -> void:
	var model := AvatarImportModel.new()
	var r := AvatarImporter.Result.new()
	r.error = "bones"
	r.missing = [&"leftHand", &"rightFoot"]
	r.file_name = "odd.glb"
	model._take(r)
	assert_eq(model.error_kind, "avatar_bones")
	assert_eq(model.missing.size(), 2)
	assert_eq(model.title, "odd")


func test_the_app_wears_an_imported_avatar_offline_and_tells_others_a_built_in() -> void:
	var r := await _import("vrm1.vrm")
	var main: Node = load("res://app/app.tscn").instantiate()
	main.args_override = PackedStringArray(["--no-start-args"])
	main.settings_path = _dir.path_join("app.cfg")
	add_child_autofree(main)
	await wait_process_frames(2)
	Settings.set_value(UserSettings.AVATAR, AvatarLibrary.setting_of(r.id))
	var avatar: AvatarController = main.avatar
	await wait_until(func() -> bool:
		var m := avatar.visual.get_node_or_null(^"Model")
		return m != null and m.find_child("Springs", true, false) != null, 10.0)
	assert_not_null(avatar.animator, "animated by the shared animator")
	assert_eq(main.presence.avatar_url, "builtin:" + String(AvatarCatalog.DEFAULT),
		"others see a built-in until avatars are shared (M9-B)")
	Settings.set_value(UserSettings.AVATAR, "bo")
	await wait_process_frames(2)
	assert_eq(main.presence.avatar_url, "builtin:bo")
