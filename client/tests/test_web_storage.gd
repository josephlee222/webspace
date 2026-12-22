extends GutTest
## Saving in a browser (WebStorage): a copy to the browser's storage after a
## change to places and again and again, and the warning where nothing is kept.

var _dir := ""
var _file := ""


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-web-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)
	_file = ProjectSettings.globalize_path(Places.FILE)
	Places.open(_dir.path_join("places.json"))


func after_each() -> void:
	Services.restore(Services.IDENTITY)
	Places.open(_file)
	OS.move_to_trash(_dir)


func test_a_change_to_places_is_copied_once_it_is_written() -> void:
	var copies := [0]
	var storage := WebStorage.new()
	storage.copy = func() -> void: copies[0] += 1
	add_child_autofree(storage)
	Places.toggle_bookmark("https://a.example/plaza", "Plaza")
	Places.toggle_bookmark("https://a.example/farm", "Farm")
	assert_eq(copies[0], 0, "not before the library has written it")
	await wait_seconds(WebStorage.SETTLE_S + 0.2)
	assert_eq(copies[0], 1, "two changes, one copy")


func test_only_browsers_get_one() -> void:
	assert_false(WebStorage.blocked())
	var host := Node.new()
	add_child_autofree(host)
	AppWebStorage.attach(host, null)
	assert_eq(host.get_child_count(), 0)


func test_the_identity_card_says_when_nothing_is_kept() -> void:
	var model := FakeModel.new()
	var card := IdentityCard.new(model)
	add_child_autofree(card)
	add_child_autofree(card.lists)
	card.render()
	assert_false(card.not_kept.visible)
	assert_true(card.warning.visible, "a new identity has no backup")
	model.kept = false
	card.render()
	assert_true(card.not_kept.visible)
	assert_false(card.warning.visible, "one warning is enough")


func test_the_warning_is_a_notice() -> void:
	AppWebStorage.warn()
	assert_eq(Notice.notices().size(), 1)
	Snackbar.clear_all()


class FakeModel:
	extends SettingsModel
	var kept := true

	func identity() -> Dictionary:
		return {tag = "", made = "", backed_up = "", locked_out = false, not_kept = not kept, servers = []}
