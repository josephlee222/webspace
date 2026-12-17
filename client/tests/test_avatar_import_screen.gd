extends GutTest
## Avatar import page: opens and closes through the router.


func test_avatar_import_opens_and_closes() -> void:
	var host := Control.new()
	host.size = Vector2(1280, 720)
	add_child_autofree(host)
	Router.mount(host)
	var screen := Router.open(&"avatar_import")
	assert_true(screen is AvatarImportScreen)
	assert_true(Router.back(), "Back closes it")
	assert_false(Router.is_open(&"avatar_import"))
	Router.reset()
