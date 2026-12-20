extends GutTest
## The sample built into the app is one project setting (BundledSample):
## its scene, its title from its own space.json, and the start page card.

var _before: Variant


func before_each() -> void:
	_before = ProjectSettings.get_setting(BundledSample.SETTING, null)


func after_each() -> void:
	ProjectSettings.set_setting(BundledSample.SETTING, _before)


func test_the_plaza_by_default() -> void:
	ProjectSettings.set_setting(BundledSample.SETTING, null)
	assert_eq(BundledSample.space_name(), "plaza")
	assert_true(BundledSample.scene_path().ends_with("samples/plaza/scene.glb"),
		"a checkout opens the repo's sample: %s" % BundledSample.scene_path())
	assert_eq(BundledSample.title(), "Plaza", "its space.json names it")


func test_the_setting_picks_another_sample() -> void:
	ProjectSettings.set_setting(BundledSample.SETTING, "farm")
	assert_true(BundledSample.scene_path().ends_with("samples/farm/scene.glb"))
	assert_eq(BundledSample.title(), "Farm")


## Not in this checkout: the copy bundled into the app opens (build.py
## assets put the plaza there), and the card names that copy.
func test_a_sample_missing_from_the_checkout_opens_the_bundled_copy() -> void:
	ProjectSettings.set_setting(BundledSample.SETTING, "no_such_space")
	assert_eq(BundledSample.scene_path(), BundledSample.DIR.path_join("scene.glb"))
	assert_eq(BundledSample.title(), "Plaza")


func test_the_start_card_names_the_sample() -> void:
	ProjectSettings.set_setting(BundledSample.SETTING, "farm")
	var page := StartScreen.new()
	add_child_autofree(page)
	page.open()
	await wait_process_frames(1)
	assert_string_contains(page.sample_button.text, "Try a sample: Farm")
