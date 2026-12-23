extends GutTest
## Pictures on walls in the editor: photos turned upright, shrunk and saved in
## the source, unused ones swept away, frames as wide as wsd makes them, and
## pieces that hang flat on the wall tapped.

const DIR := "user://test_photos"

var photos: CreatorPhotos


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	photos = CreatorPhotos.new()
	photos.open(DIR)


func after_each() -> void:
	photos.open("")
	CreatorProjects.remove_tree(DIR)


## `w` x `h` pixels, red on the left half and blue on the right.
func _photo(w: int, h: int) -> Image:
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color.BLUE)
	img.fill_rect(Rect2i(0, 0, w / 2, h), Color.RED)
	return img


## A JPEG whose EXIF header says it was taken `way` up.
func _taken(img: Image, way: int, big_endian := false) -> PackedByteArray:
	var tiff := StreamPeerBuffer.new()
	tiff.big_endian = big_endian
	tiff.put_data(("MM" if big_endian else "II").to_ascii_buffer())
	tiff.put_u16(42)
	tiff.put_u32(8)
	tiff.put_u16(1)
	tiff.put_u16(0x0112)
	tiff.put_u16(3)
	tiff.put_u32(1)
	tiff.put_u16(way)
	tiff.put_u16(0)
	tiff.put_u32(0)
	var app := PackedByteArray([0xFF, 0xE1, 0, tiff.get_size() + 8]) + "Exif".to_ascii_buffer() + PackedByteArray([0, 0]) + tiff.data_array
	var jpg := img.save_jpg_to_buffer()
	return jpg.slice(0, 2) + app + jpg.slice(2)


func _saved(photo: Dictionary) -> Image:
	var img := Image.new()
	assert_eq(ImageKind.decode(photo.bytes, img), OK)
	return img


func test_a_photo_is_shrunk() -> void:
	var img := _saved(CreatorPhotos.shrink(_photo(3000, 1500).save_jpg_to_buffer()))
	assert_eq(img.get_size(), Vector2i(Contract.PICTURE_SIDE, Contract.PICTURE_SIDE / 2))
	assert_eq(CreatorPhotos.shrink(_photo(400, 300).save_webp_to_buffer()).ext, "jpg", "wsd reads no WebP")
	assert_eq(CreatorPhotos.shrink(_photo(64, 64).save_png_to_buffer()).ext, "png", "pixel art keeps its edges")
	var sticker := Image.create_empty(400, 400, false, Image.FORMAT_RGBA8)
	assert_eq(CreatorPhotos.shrink(sticker.save_png_to_buffer()).ext, "png", "see-through stays see-through")
	assert_eq(CreatorPhotos.shrink("not a picture".to_utf8_buffer()), {})


func test_a_photo_is_turned_the_way_it_was_held() -> void:
	# Where the red half goes for each way up: [size, a red corner, a blue corner].
	var img := _photo(400, 200)
	var red := {1: [10, 10], 2: [390, 10], 3: [390, 190], 4: [10, 190], 5: [10, 10], 6: [10, 10], 7: [10, 390], 8: [10, 390]}
	for way: int in red:
		var data := _taken(img, way, way % 2 == 0)
		assert_eq(ImageKind.orientation(data), way)
		var out := _saved(CreatorPhotos.shrink(data))
		assert_eq(out.get_size(), Vector2i(400, 200) if way <= 4 else Vector2i(200, 400), "way %d" % way)
		var c := out.get_pixel(red[way][0], red[way][1])
		assert_true(c.r > 0.8 and c.b < 0.2, "way %d: red at %s" % [way, red[way]])
	assert_eq(ImageKind.orientation(img.save_jpg_to_buffer()), 1)
	assert_eq(ImageKind.orientation(_taken(img, 6).slice(0, 30)), 1, "a cut-off header is upright")


func test_a_photo_goes_into_the_source_once_and_shows() -> void:
	photos.picker = func() -> Dictionary: return {ok = true, bytes = _photo(300, 200).save_png_to_buffer()}
	var file := await photos.choose()
	assert_true(CreatorPhotos.safe(file) and file.begins_with("pictures/photo-") and file.ends_with(".jpg"), file)
	assert_eq(await photos.choose(), file, "the same photo is the same file")
	assert_eq(photos.own(), [file] as Array[String])
	assert_null(photos.texture(file), "still loading")
	if not photos._textures.has(file):
		await wait_for_signal(photos.loaded, 5.0)
	assert_eq(photos.texture(file).get_size(), Vector2(300, 200))
	for n in CreatorPhotos.BUILTINS:
		assert_not_null(photos.texture("builtin:" + n), n)
	var on_disk := Array(DirAccess.get_files_at(
		ProjectSettings.globalize_path("res://").path_join("../server/internal/pieces/library/pictures"))).map(
		func(f: String) -> String: return f.get_basename())
	var listed := CreatorPhotos.BUILTINS.keys()
	listed.sort()
	assert_eq(on_disk, Array(listed), "the library's pictures and the app's list")


func test_a_file_that_is_no_picture_says_so() -> void:
	photos.picker = func() -> Dictionary: return {ok = true, bytes = "hello".to_utf8_buffer()}
	assert_eq(await photos.choose(), "")
	assert_false(photos.busy)
	photos.picker = func() -> Dictionary: return {ok = false, cancelled = true}
	assert_eq(await photos.choose(), "")


func test_photos_nobody_uses_are_swept_away() -> void:
	for f: String in ["photo-aa.jpg", "photo-bb.jpg", "mine.png"]:
		CreatorProjects.write_file(DIR.path_join("pictures").path_join(f), PackedByteArray([1]))
	CreatorPhotos.sweep(DIR, '{"image": "pictures/photo-bb.jpg"}')
	assert_eq(photos.own(), ["pictures/mine.png", "pictures/photo-bb.jpg"] as Array[String])


## The sizes server/internal/voxbuild/pictures_test.go holds wsd to.
func test_frames_are_as_big_as_wsd_makes_them() -> void:
	for c: Array in [[300, 200, 32, 22], [200, 300, 22, 32], [500, 500, 32, 32], [2000, 20, 32, 2]]:
		var fit := CreatorPhotos.fit(c[0], c[1], 2.0, true)
		assert_eq(fit.cells, Vector2i(c[2], c[3]))
		assert_eq(fit.border, 2)
		var part: Rect2 = fit.part
		assert_almost_eq(part.size.x * c[0] / (part.size.y * c[1]), float(c[2]) / c[3], 0.001, "cut, never stretched")
	assert_eq(CreatorPhotos.fit(100, 100, 1.0, false).border, 0)


func test_a_picture_makes_the_source_version_10_while_it_is_there() -> void:
	var doc := {"version": 9}
	var p := CreatorPieces.new(doc)
	var sign_ := p.add("sign_board", Vector3.ZERO)
	assert_eq(int(doc.version), 9)
	var pic := p.add("picture", Vector3.ZERO)
	assert_eq(int(doc.version), 10)
	p.remove(sign_)
	assert_eq(int(doc.version), 10)
	p.remove(pic)
	assert_eq(int(doc.version), 9, "older servers take it again")


func test_a_picture_hangs_flat_on_the_wall() -> void:
	var p := CreatorPieces.new({"version": 9})
	var pic := p.add("picture", Vector3.ZERO)
	# A wall facing -X at x = 3.125, tapped 2.03 m over a floor at 0.5.
	p.hang(pic, Vector3(3.125, 2.53, 1.07), Vector3.LEFT, 0.5)
	assert_eq(p.position_of(pic), Vector3(3.125, 0.5, 1.0), "flat against it, on the grid along it")
	assert_eq(p.yaw_of(pic), 270.0)
	assert_almost_eq(float(p.settings(pic).height), 2.0, 0.001)
	var neon := p.add("neon_sign", Vector3.ZERO)
	p.hang(neon, Vector3(1.0, 2.6, -4.0), Vector3.BACK, 0.0)
	assert_almost_eq(p.position_of(neon), Vector3(1.0, 2.5, -3.9375), Vector3.ONE * 0.001, "in front of the wall, up where it was tapped")
	assert_eq(p.hangs(p.add("lamp", Vector3.ZERO)), null)


func test_the_preview_shows_the_picture_in_its_frame() -> void:
	var markers: CreatorMarkers = add_child_autofree(CreatorMarkers.new())
	markers.use_photos(photos)
	var p := CreatorPieces.new({})
	var pic := p.add("picture", Vector3.ZERO)
	markers.sync(p)
	var box := markers.view(pic).bounds
	assert_almost_eq(box.end.y, 1.0 + (22 + 4) * 0.0625, 0.3, "hangs a metre up")
	photos.picker = func() -> Dictionary: return {ok = true, bytes = _photo(200, 200).save_png_to_buffer()}
	p.set_setting(pic, "image", await photos.choose())
	watch_signals(markers)
	markers.sync(p)
	await wait_for_signal(markers.picture_ready, 5.0)
	assert_signal_emitted(markers, "picture_ready", "drawn again once the photo is in")
	markers.sync(p)
	assert_almost_eq(markers.view(pic).bounds.end.y, 1.0 + (32 + 4) * 0.0625, 0.001)
