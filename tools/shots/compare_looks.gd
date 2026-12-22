extends SceneTree
## Compares two folders of pictures of the same views (`build.py looks`):
##   -- <the app's> <a browser's> <output folder>
## Edges, moving clouds and flickering signs may differ; how light and what
## colour each part of the picture is may not. So both are shrunk to a few
## large tiles, and the tiles compared. Writes <view>.png with the two side by
## side, and exits with 1 when a view differs too much.

const TILES := Vector2i(16, 9)
## How far a tile's red, green or blue may be off, 0 to 255: over the whole
## picture, and in its worst tile.
const MEAN_MAX := 11.0
const WORST_MAX := 45.0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var bad := 0
	var seen := 0
	for f in DirAccess.get_files_at(args[0]):
		if f.get_extension() != "png":
			continue
		seen += 1
		var app := Image.load_from_file(args[0].path_join(f))
		var browser := Image.load_from_file(args[1].path_join(f)) if FileAccess.file_exists(args[1].path_join(f)) else null
		if browser == null or browser.get_size() != app.get_size():
			print("looks: %s: no picture from the browser renderer" % f)
			bad += 1
			continue
		_side_by_side(app, browser).save_png(args[2].path_join(f))
		var d := _difference(app, browser)
		var ok := d.x <= MEAN_MAX and d.y <= WORST_MAX
		print("looks: %-28s %s  off by %4.1f on average, %5.1f at worst" % [f.get_basename(), "same" if ok else "DIFFERS", d.x, d.y])
		if not ok:
			bad += 1
	print("looks: %d views, %d not the same (at most %.0f on average, %.0f at worst)" % [seen, bad, MEAN_MAX, WORST_MAX])
	quit(1 if bad > 0 or seen == 0 else 0)


## (mean, worst) difference of the tiles' channels.
static func _difference(a: Image, b: Image) -> Vector2:
	var small: Array[PackedByteArray] = []
	for img: Image in [a, b]:
		var s: Image = img.duplicate()
		s.convert(Image.FORMAT_RGB8)
		# In halves, so every pixel counts.
		while s.get_width() > TILES.x * 2:
			s.resize(maxi(s.get_width() / 2, TILES.x), maxi(s.get_height() / 2, TILES.y), Image.INTERPOLATE_BILINEAR)
		s.resize(TILES.x, TILES.y, Image.INTERPOLATE_BILINEAR)
		small.append(s.get_data())
	var sum := 0.0
	var worst := 0.0
	for i in small[0].size():
		var d := absf(float(small[0][i]) - float(small[1][i]))
		sum += d
		worst = maxf(worst, d)
	return Vector2(sum / small[0].size(), worst)


static func _side_by_side(a: Image, b: Image) -> Image:
	var out := Image.create_empty(a.get_width() * 2, a.get_height(), false, Image.FORMAT_RGB8)
	for i in 2:
		var img: Image = [a, b][i].duplicate()
		img.convert(Image.FORMAT_RGB8)
		out.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i(a.get_width() * i, 0))
	return out
