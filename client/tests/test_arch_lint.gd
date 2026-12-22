extends GutTest
## ArchLint: structure rules for views. The allow-list only shrank, and is
## empty.


func test_no_new_structure_problems() -> void:
	assert_eq(ArchLint.problems(), PackedStringArray(), "see docs/ui.md, Checks")
	assert_eq(ArchLint.ALLOWED, {}, "fix the code instead of allowing it")


func test_rules_fire_and_comments_do_not() -> void:
	var dir := OS.get_cache_dir().path_join("webspace-arch-lint-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(dir.path_join("views"))
	DirAccess.make_dir_recursive_absolute(dir.path_join("kit"))
	var view := FileAccess.open(dir.path_join("views/page.gd"), FileAccess.WRITE)
	view.store_string("class_name FakePage\nextends Control\n# Color(1, 0, 0) in a comment is fine\n"
		+ "var c := Color(1, 0, 0)\nvar b := Button.new()\nfunc _ready():\n\tMotion.show(self)\n"
		+ "\tPlaces.history()\n\tcustom_minimum_size.x = Ui.dp(12)\n\tMotion.show(panel)\n"
		+ "\tvar t := tr(\"Places\") + \"#Color(\\\"\" # Places\n\tvar u := tr('Places') + \"\\\\\" + Color(0, 0, 0)\n")
	view.close()
	var kit := FileAccess.open(dir.path_join("kit/widget.gd"), FileAccess.WRITE)
	kit.store_string("extends Control\nvar page: FakePage\n")
	kit.close()
	var found := ArchLint.scan([dir.path_join("views")], dir.path_join("kit"))
	var page: Dictionary = found[dir.path_join("views/page.gd")]
	assert_eq(page.get("color_literal"), [4, 12], "comment and strings skipped, code after a string caught")
	assert_eq(page.get("raw_container"), [5])
	assert_eq(page.get("opens_itself"), [7], "showing itself is caught; showing a part (line 10) is fine")
	assert_eq(page.get("services_in_view"), [8], "a word in a string (line 11) is text")
	assert_eq(page.get("dp_literal"), [9])
	assert_eq(found[dir.path_join("kit/widget.gd")], {"kit_knows_app": [2]})
	var problems := ArchLint.problems({dir.path_join("views/page.gd"): ["color_literal", "long_file"]},
		[dir.path_join("views")], dir.path_join("kit"))
	assert_true(Array(problems).any(func(p: String) -> bool: return p.ends_with("long_file: no longer needed, remove it from ArchLint.ALLOWED")),
		"stale entries are reported")
	assert_false(Array(problems).any(func(p: String) -> bool: return p.contains("color_literal")), "allowed")
	for f in ["views/page.gd", "kit/widget.gd"]:
		DirAccess.remove_absolute(dir.path_join(f))


## Godot runs a parent's _init() only through super(): a subclass that
## skips it loses the parent's set-up (TitlePill lost Card's focus mode). A
## plain wait for a worker can freeze the app (Workers).
func test_rules_for_every_script() -> void:
	var dir := OS.get_cache_dir().path_join("webspace-arch-init-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(dir.path_join("views"))
	DirAccess.make_dir_recursive_absolute(dir.path_join("kit"))
	var files := {
		"kit/base.gd": "class_name FakeBase\nextends Control\nfunc _init() -> void:\n\tfocus_mode = FOCUS_ALL\n",
		"views/skips.gd": "extends FakeBase\nfunc _init() -> void:\n\tname = \"Skips\"\n",
		"views/calls.gd": "extends FakeBase\nfunc _init() -> void:\n\t# set-up first\n\tsuper()\n\tname = \"Calls\"\n",
		"views/plain.gd": "extends Control\nfunc _init() -> void:\n\tname = \"Plain\"\n",
		"views/waits_model.gd": "extends RefCounted\nfunc close() -> void:\n\tWorkers.wait(1)\n"
			+ "\tWorkerThreadPool.wait_for_task_completion(1)\n",
	}
	for f: String in files:
		var file := FileAccess.open(dir.path_join(f), FileAccess.WRITE)
		file.store_string(files[f])
		file.close()
	var found := ArchLint.scan([dir.path_join("views")], dir.path_join("kit"))
	assert_eq(found.get(dir.path_join("views/skips.gd"), {}).get("skips_parent_init"), [2])
	assert_false(found.has(dir.path_join("views/calls.gd")), "super() first, after a comment")
	assert_false(found.has(dir.path_join("views/plain.gd")), "engine parents are not ours")
	assert_eq(found.get(dir.path_join("views/waits_model.gd"), {}).get("plain_wait"), [4], "models too")
	for f: String in files:
		DirAccess.remove_absolute(dir.path_join(f))
