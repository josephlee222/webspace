extends GutTest
## Shortcuts screen.


func test_shortcuts_opens_and_closes() -> void:
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	Router.mount(host)
	var screen := Router.open(&"shortcuts")
	assert_true(screen is ShortcutsScreen)
	assert_true(Router.back(), "Back closes it")
	assert_false(Router.is_open(&"shortcuts"))
	Router.reset()
