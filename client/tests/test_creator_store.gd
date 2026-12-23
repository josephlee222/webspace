extends GutTest
## The editor's local projects. Templates copy into user://creator,
## voxspace.json keeps ints and floats apart, an untouched save is byte for
## byte, edits save and load back, empty layers are parked, and the world
## meshes bricks and makes colliders.

const ROOT := "user://test_creator"

var _projects: CreatorProjects


func before_each() -> void:
	CreatorProjects.remove_tree(ROOT)
	DirAccess.make_dir_recursive_absolute(ROOT)
	_projects = CreatorProjects.new(ROOT)


func after_all() -> void:
	CreatorProjects.remove_tree(ROOT)


func test_templates_are_bundled_and_read_back_byte_for_byte() -> void:
	for t in CreatorTemplates.bundled():
		var name: String = t.name
		var path := CreatorTemplates.BUNDLED.path_join(name).path_join("voxspace.json")
		var text := FileAccess.get_file_as_string(path)
		assert_ne(text, "", "%s is bundled" % name)
		var doc: Variant = WebspaceVoxelWorld.parse_source(text)
		assert_true(doc is Dictionary, name)
		assert_eq(WebspaceVoxelWorld.dump_source(doc), text, "%s comes back as the kit wrote it" % name)
		assert_eq(typeof(doc.version), TYPE_INT, "ints stay ints")
		assert_eq(typeof(doc.layers[0].voxel), TYPE_FLOAT, "floats stay floats")


func test_bad_json_is_null() -> void:
	assert_null(WebspaceVoxelWorld.parse_source("{nope"))
	assert_null(WebspaceVoxelWorld.parse_source("[1, 2]"), "a source is an object")


func test_create_list_rename_remove() -> void:
	var a := _projects.create("  First\nspace ", "lawn")
	assert_eq(a.length(), CreatorProjects.ID_LENGTH)
	assert_eq(_projects.create("x", "castle"), "", "unknown template")
	var b := _projects.create("", "island")
	assert_ne(b, "")
	assert_true(FileAccess.file_exists(_projects.source_dir(a).path_join("voxels/ground.vox")))
	var list := _projects.list()
	assert_eq(list.size(), 2)
	assert_eq(_projects.meta(a).title, "First space", "titles are one trimmed line")
	assert_eq(_projects.meta(b).title, "My space", "never empty")
	assert_eq(_projects.meta(a).template, "lawn")
	var doc: Dictionary = _source_doc(a)
	assert_eq(doc.manifest.title, "First space", "the space carries the title")

	assert_true(_projects.rename(a, "Renamed"))
	assert_eq(_projects.meta(a).title, "Renamed")
	assert_eq(_source_doc(a).manifest.title, "Renamed")
	assert_eq(_projects.list()[0].id, a, "last saved first")

	assert_true(_projects.remove(b))
	assert_false(DirAccess.dir_exists_absolute(_projects.folder(b)))
	assert_eq(_projects.list().size(), 1)
	assert_false(_projects.remove("../../etc"), "ids are checked")
	assert_eq(_projects.meta("nope"), {})


func test_an_untouched_save_is_byte_for_byte() -> void:
	var id := _projects.create("Garden", "garden")
	var dir := _projects.source_dir(id)
	var before_doc := FileAccess.get_file_as_bytes(dir.path_join("voxspace.json"))
	var before_vox := FileAccess.get_file_as_bytes(dir.path_join("voxels/world.vox"))
	var s := CreatorSource.open(dir)
	assert_eq(s.error, "")
	assert_eq(s.world.layer_count(), 2)
	assert_eq(s.take_save(), {}, "nothing changed, nothing to save")
	s.note_doc()
	s.note_edit(0)
	assert_eq(s.save_now(), "")
	assert_eq(FileAccess.get_file_as_bytes(dir.path_join("voxspace.json")), before_doc)
	assert_eq(FileAccess.get_file_as_bytes(dir.path_join("voxels/world.vox")), before_vox)
	assert_false(FileAccess.file_exists(dir.path_join("voxspace.json.part")))


func test_edits_save_and_load_back() -> void:
	var id := _projects.create("Lawn", "lawn")
	var dir := _projects.source_dir(id)
	var s := CreatorSource.open(dir)
	var cubes := s.world.layer_cubes(0)
	# A tower past the lawn's bounds: the save widens them.
	assert_eq(s.world.box(0, Vector3i(80, 0, 80), Vector3i(81, 9, 81), 1), 40)
	s.note_edit(0)
	assert_true(s.has_changes())
	var save := s.take_save()
	assert_false(s.has_changes(), "taken")
	assert_eq(CreatorSource.write(save), "")
	var back := CreatorSource.open(dir)
	assert_eq(back.error, "")
	assert_eq(back.world.layer_cubes(0), cubes + 40)
	assert_eq(back.world.get_cell(0, Vector3i(81, 9, 81)), 1)
	var hi: Array = back.doc.layers[0].bounds.hi
	assert_almost_eq(float(hi[0]), 20.5, 0.0001, "bounds grew to hold the tower")
	assert_true(back.world.undo() == false, "a fresh open has no history")


func test_empty_layers_are_parked_and_restored() -> void:
	var id := _projects.create("Room", "room")
	var dir := _projects.source_dir(id)
	var s := CreatorSource.open(dir)
	assert_eq(s.world.layer_count(), 2)
	var details := s.world.layer_cubes(1)
	assert_gt(details, 0)
	# Erase every detail cube.
	var bounds: Dictionary = s.world.layer_bounds(1)
	var v := s.world.layer_voxel(1)
	var lo := Vector3i(roundi(bounds.lo[0] / v), roundi(bounds.lo[1] / v), roundi(bounds.lo[2] / v))
	var hi := Vector3i(roundi(bounds.hi[0] / v), roundi(bounds.hi[1] / v), roundi(bounds.hi[2] / v))
	assert_eq(s.world.box(1, lo, hi - Vector3i.ONE, 0), details)
	s.note_edit(1)
	assert_eq(s.save_now(), "")
	var raw: Dictionary = WebspaceVoxelWorld.parse_source(FileAccess.get_file_as_string(dir.path_join("voxspace.json")))
	assert_eq(raw.layers.size(), 1, "the empty layer is out of the built list")
	assert_eq(raw.editor.empty_layers[0].name, "details")
	var back := CreatorSource.open(dir)
	assert_eq(back.error, "")
	assert_eq(back.world.layer_count(), 2, "and back in the editor")
	assert_eq(back.world.layer_name(1), "details")
	assert_false(back.doc.has("editor"))


func test_autosave_waits_for_its_interval() -> void:
	var s := CreatorSource.open(_projects.source_dir(_projects.create("A", "lawn")))
	assert_false(s.autosave_due())
	s.note_edit(0)
	var now := Time.get_ticks_msec()
	assert_false(s.autosave_due(now))
	assert_true(s.autosave_due(now + CreatorSource.AUTOSAVE_MS))
	s.take_save()
	assert_false(s.autosave_due(now + CreatorSource.AUTOSAVE_MS * 2))


func test_bricks_mesh_and_layers_collide() -> void:
	var s := CreatorSource.open(_projects.source_dir(_projects.create("I", "island")))
	var dirty := s.world.take_dirty()
	assert_gt(dirty.size(), 0, "a loaded layer is all to mesh")
	assert_eq(dirty.size() % 4, 0)
	var bricks := s.world.layer_bricks(0)
	assert_eq(bricks.size() % 3, 0)
	var meshed := 0
	for i in range(0, bricks.size(), 3):
		var m: Dictionary = s.world.mesh_brick(0, Vector3i(bricks[i], bricks[i + 1], bricks[i + 2]))
		if not (m.solid as Array).is_empty():
			meshed += 1
			var arrays: Array = m.solid
			assert_eq(arrays.size(), Mesh.ARRAY_MAX)
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			assert_eq(mesh.get_surface_count(), 1)
	assert_gt(meshed, 0)
	var boxes := s.world.auto_boxes(0)
	assert_gt(boxes.size(), 0)
	assert_eq(boxes.size() % 6, 0)
	var far: Dictionary = s.world.mesh_brick(0, Vector3i(bricks[0], bricks[1], bricks[2]), 2)
	assert_true(far.has("origin"), "the coarse copy meshes too")


func test_stamps_copy_and_paste_through_the_binding() -> void:
	var s := CreatorSource.open(_projects.source_dir(_projects.create("R", "room")))
	var w := s.world
	var stamp := w.copy(0, Vector3i(0, 0, 0), Vector3i(3, 3, 3))
	assert_eq(stamp.size, Vector3i(4, 4, 4))
	assert_eq((stamp.cells as PackedByteArray).size(), 64)
	w.box(0, Vector3i(60, 20, 60), Vector3i(61, 20, 61), 2)
	var one := w.copy(0, Vector3i(60, 20, 60), Vector3i(61, 20, 61))
	assert_eq(w.paste(0, one, Vector3i(60, 25, 60), 1), 4)
	assert_true(w.can_undo())
	assert_true(w.undo())
	assert_eq(w.get_cell(0, Vector3i(60, 25, 60)), 0)
	assert_eq(w.paste(0, {"size": Vector3i(2, 2, 2), "cells": PackedByteArray([1])}, Vector3i.ZERO), -1,
		"a torn stamp is refused")


func _source_doc(id: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(_projects.source_dir(id).path_join("voxspace.json"))
	return WebspaceVoxelWorld.parse_source(text)
