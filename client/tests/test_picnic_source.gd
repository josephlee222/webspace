extends GutTest
## Picnic Park (samples/picnic) is an editor project. Its source opens in the
## editor with nothing to fix, uses every piece the oldest app it opens in
## has, and an untouched save writes the same bytes back, so the committed files are
## exactly what the editor keeps.

const SOURCE := "../samples/picnic"
const FILES: Array[String] = ["voxspace.json", "voxels/ground.vox", "voxels/details.vox", "voxels/foliage.vox"]

var _dir := ""


func before_each() -> void:
	_dir = "user://test-picnic-%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(_dir.path_join("voxels"))
	var from := ProjectSettings.globalize_path("res://").path_join(SOURCE)
	for f in FILES:
		DirAccess.copy_absolute(from.path_join(f), _dir.path_join(f))


func after_each() -> void:
	for f in FILES:
		DirAccess.remove_absolute(_dir.path_join(f))
	DirAccess.remove_absolute(_dir.path_join("voxels"))
	DirAccess.remove_absolute(_dir)


func test_it_opens_in_the_editor_with_nothing_to_fix() -> void:
	var s := CreatorSource.open(_dir)
	assert_eq(s.error, "")
	assert_eq(s.world.layer_count(), 3)
	var pieces := CreatorPieces.new(s.doc)
	assert_eq(pieces.problems(), [], "every When/Then line names a piece that is there")
	var problems := CreatorChecks.run(s.doc, s.world, 0).filter(
		func(p: Dictionary) -> bool: return p.level == CreatorChecks.Level.PROBLEM)
	assert_eq(problems, [], "the editor's own checks pass")


func test_every_piece_is_used() -> void:
	var s := CreatorSource.open(_dir)
	var used := {}
	for p: Dictionary in s.doc.pieces:
		used[String(p.kind)] = true
	var lib := CreatorLibrary.shared()
	var logic: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
		ProjectSettings.globalize_path("res://").path_join(SOURCE).path_join("logic.json")))
	for kind in lib.kinds():
		if String(lib.template(kind).get("min_app", "0")).naturalnocasecmp_to(logic.min_app) > 0:
			continue
		assert_true(used.has(kind), "Picnic Park uses a %s" % kind)


func test_an_untouched_save_is_byte_for_byte() -> void:
	var before: Array[String] = []
	for f in FILES:
		before.append(FileAccess.get_md5(_dir.path_join(f)))
	var s := CreatorSource.open(_dir)
	assert_eq(s.take_save(), {}, "opening changes nothing")
	s.note_doc()
	for i in s.world.layer_count():
		s.note_edit(i)
	assert_eq(s.save_now(), "")
	for i in FILES.size():
		assert_eq(FileAccess.get_md5(_dir.path_join(FILES[i])), before[i], FILES[i])
