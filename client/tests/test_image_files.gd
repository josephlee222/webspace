extends GutTest
## Pictures read from files the asset cache keeps: the cache names files by
## their hash, with no extension, so they are decoded by their first bytes
## (ImageKind.load_file). Image.load_from_file picks a loader by extension
## and failed on every space thumbnail ("Failed to load image. Error 15",
## 0.2 device check).

const WsdProcess := preload("res://tests/helpers/wsd_process.gd")

var _dir := ""


func before_each() -> void:
	_dir = OS.get_cache_dir().path_join("webspace-gut-images-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(_dir)


func after_each() -> void:
	WsdProcess._remove_dir(_dir)


## A 32 x 18 picture saved as PNG under a cache-like name (no extension).
func _cached_png() -> String:
	var img := Image.create(32, 18, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.2, 0.6, 0.9))
	var path := _dir.path_join("9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(img.save_png_to_buffer())
	f.close()
	return path


func test_load_file_reads_by_content_not_name() -> void:
	var img := ImageKind.load_file(_cached_png())
	assert_not_null(img, "a PNG with no extension")
	if img:
		assert_eq(img.get_size(), Vector2i(32, 18))
	var junk := _dir.path_join("junk")
	var f := FileAccess.open(junk, FileAccess.WRITE)
	f.store_string("not a picture")
	f.close()
	assert_null(ImageKind.load_file(junk), "not a picture: null, no engine error")
	assert_null(ImageKind.load_file(_dir.path_join("missing")), "no file: null")


func test_space_title_pill_shows_the_cached_thumbnail() -> void:
	var space := SpaceModel.new()
	space.url = "https://example.test/gallery"
	space._on_thumbnail(_cached_png())
	await wait_until(func() -> bool: return space.picture != null, 3.0)
	assert_not_null(space.picture, "decoded on a worker, then shown")


func test_space_thumbnail_for_a_space_left_is_dropped() -> void:
	var space := SpaceModel.new()
	space.url = "https://example.test/gallery"
	space._on_thumbnail(_cached_png())
	space.url = "https://example.test/plaza"  # moved on before it decoded
	await wait_frames(10)
	assert_null(space.picture)


func test_history_copies_a_cached_thumbnail() -> void:
	var dest := _dir.path_join("thumbs/x.png")
	Places._copy_thumbnail(_cached_png(), dest)
	assert_true(FileAccess.file_exists(dest), "saved for the start page")
	var img := Image.load_from_file(dest)
	assert_true(img != null and not img.is_empty())
