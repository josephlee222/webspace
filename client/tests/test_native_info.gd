extends GutTest
## M0.3: the GDExtension loads and exposes WebspaceInfo.version().


func test_extension_class_is_registered() -> void:
	assert_true(ClassDB.class_exists("WebspaceInfo"), "WebspaceInfo should be registered by the GDExtension")


func test_version_is_semver() -> void:
	var v: String = ClassDB.class_call_static("WebspaceInfo", "version")
	var re := RegEx.create_from_string("^\\d+\\.\\d+\\.\\d+$")
	assert_not_null(re.search(v), "version() should look like 1.2.3, got '%s'" % v)
