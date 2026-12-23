class_name CreatorPhotos
extends RefCounted
## The pictures a space hangs on its walls (docs/creating.md): the library's
## built-in ones and the maker's own photos, which live in the source's
## pictures/ folder.
##
## A photo is turned the way it was held, shrunk to Contract.PICTURE_SIDE
## pixels and saved again (which also leaves out where it was taken), under a
## name made from what it holds, so the same photo twice is one file. Decoding
## and saving run on worker threads; texture() answers null until a picture is
## in and `loaded` says so.

signal loaded(file: String)

const FOLDER := "pictures"
const BUILTIN := "builtin:"
## The library's (server/internal/pieces/library/pictures), and what they show.
const BUILTINS := {"hills": "Hills", "sunset": "Sunset", "waves": "Waves", "city": "City", "aurora": "Aurora",
	"flower": "Flower", "balloons": "Balloons", "blocks": "Blocks"}
const EXTENSIONS: PackedStringArray = ["jpg", "jpeg", "png", "webp"]
const MIME_TYPES := "image/jpeg,image/png,image/webp"
## The largest file a photo is read from.
const MAX_FILE_BYTES := 48 << 20
## A picture this small is pixel art: it keeps its hard edges.
const PIXEL_ART := 128
## Photos the app added; other files in the folder are left alone.
const OWN_PREFIX := "photo-"
const JPEG_QUALITY := 0.88
## The cubes of a frame, and what wsd (voxbuild/pictures.go) makes of one.
const FRAME_VOXEL := 0.0625

## The open source's folder, "" when none is open.
var dir := ""
## Tests swap the picker: func() -> what FilePicker.pick() answers.
var picker: Callable
## A photo is being picked or added.
var busy := false
var _textures := {}  # file -> Texture2D, or null once it couldn't be read
var _loading := {}  # file -> task


func open(source_dir: String) -> void:
	dir = source_dir
	_textures.clear()


## The picture `file` names ("builtin:hills", "pictures/cat.jpg"); null while it
## loads (`loaded` follows) and when it can't be read.
func texture(file: String) -> Texture2D:
	if _textures.has(file):
		return _textures[file]
	if file.begins_with(BUILTIN):
		var name := file.trim_prefix(BUILTIN)
		_textures[file] = load(CreatorLibrary.DIR.path_join(FOLDER).path_join(name + ".png")) if name in BUILTINS else null
		return _textures[file]
	if dir != "" and safe(file) and not _loading.has(file):
		var path := dir.path_join(file)
		var got: Array[Image] = [null]
		_loading[file] = WorkerThreadPool.add_task(func() -> void:
			got[0] = ImageKind.load_file(path)
			if got[0]:
				got[0].generate_mipmaps()
			_arrived.call_deferred(file, path, got), false, "creator picture")
	return null


func _arrived(file: String, path: String, got: Array[Image]) -> void:
	Workers.wait(_loading[file])
	_loading.erase(file)
	if path != dir.path_join(file):
		return  # another space is open by now
	_textures[file] = ImageTexture.create_from_image(got[0]) if got[0] else null
	loaded.emit(file)


## The maker's own pictures in this source, by name.
func own() -> Array[String]:
	var out: Array[String] = []
	if dir != "" and DirAccess.dir_exists_absolute(dir.path_join(FOLDER)):
		for f in DirAccess.get_files_at(dir.path_join(FOLDER)):
			if safe(FOLDER.path_join(f)):
				out.append(FOLDER.path_join(f))
	return out


## Lets the maker pick a photo and adds it to the source: its file, or ""
## when they cancelled or it couldn't be read (which a notice says).
func choose() -> String:
	if busy or dir == "":
		return ""
	busy = true
	var picked: Dictionary
	if picker.is_valid():
		picked = await picker.call()
	else:
		picked = await FilePicker.new().pick(tr("Choose a photo"), EXTENSIONS, MAX_FILE_BYTES,
			OS.SYSTEM_DIR_PICTURES, MIME_TYPES)
	var file := ""
	if picked.get("ok", false):
		var out := [{}]
		var bytes: PackedByteArray = picked.bytes
		var into := dir
		var task := WorkerThreadPool.add_task(func() -> void: out[0] = add(into, bytes), false, "creator photo")
		while not WorkerThreadPool.is_task_completed(task):
			await (Engine.get_main_loop() as SceneTree).process_frame
		Workers.wait(task)
		file = out[0].file if into == dir else ""
		if out[0].error != "":
			Snackbar.say(out[0].error)
	elif picked.get("too_large", false):
		Snackbar.say(tr("That file is too big. Pick a photo of up to %d MB.") % (MAX_FILE_BYTES >> 20))
	elif not picked.get("cancelled", false):
		Snackbar.say(tr("Couldn't read that file."))
	busy = false
	return file


## Shrinks the photo in `data` and saves it in `source_dir`'s pictures folder:
## {file, error}. Any thread.
static func add(source_dir: String, data: PackedByteArray) -> Dictionary:
	var photo := shrink(data)
	if photo.is_empty():
		return {file = "", error = translate("This app can't read that picture. Pick a JPEG, PNG or WebP one.")}
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(photo.bytes)
	var file := "%s/%s%s.%s" % [FOLDER, OWN_PREFIX, h.finish().hex_encode().left(12), photo.ext]
	var path := source_dir.path_join(file)
	if not FileAccess.file_exists(path) and not CreatorProjects.write_file(path, photo.bytes):
		return {file = "", error = translate("Couldn't add the photo: is the device's storage full?")}
	return {file = file, error = ""}


## The photo in `data` upright and at most Contract.PICTURE_SIDE a side:
## {bytes, ext}, or {} when it isn't a picture. Any thread.
static func shrink(data: PackedByteArray) -> Dictionary:
	var img := Image.new()
	if ImageKind.decode(data, img) != OK or img.is_empty():
		return {}
	if img.is_compressed() and img.decompress() != OK:
		return {}
	var side := maxi(img.get_width(), img.get_height())
	if side > Contract.PICTURE_SIDE:
		var k := float(Contract.PICTURE_SIDE) / side
		img.resize(maxi(roundi(img.get_width() * k), 1), maxi(roundi(img.get_height() * k), 1), Image.INTERPOLATE_LANCZOS)
	_upright(img, ImageKind.orientation(data))
	img.clear_mipmaps()
	if img.detect_alpha() != Image.ALPHA_NONE:
		img.convert(Image.FORMAT_RGBA8)
		return {bytes = img.save_png_to_buffer(), ext = "png"}
	img.convert(Image.FORMAT_RGB8)
	if side <= PIXEL_ART:
		return {bytes = img.save_png_to_buffer(), ext = "png"}
	return {bytes = img.save_jpg_to_buffer(JPEG_QUALITY), ext = "jpg"}


## Turns a photo the way its camera was held (EXIF orientation 1 to 8).
static func _upright(img: Image, orientation: int) -> void:
	match orientation:
		2:
			img.flip_x()
		3:
			img.rotate_180()
		4:
			img.flip_y()
		5:
			img.rotate_90(CLOCKWISE)
			img.flip_x()
		6:
			img.rotate_90(CLOCKWISE)
		7:
			img.rotate_90(COUNTERCLOCKWISE)
			img.flip_x()
		8:
			img.rotate_90(COUNTERCLOCKWISE)


## Deletes the app's own photos that `text` (voxspace.json) doesn't name: ones
## swapped for another or undone. Any thread.
static func sweep(source_dir: String, text: String) -> void:
	var folder := source_dir.path_join(FOLDER)
	if not DirAccess.dir_exists_absolute(folder):
		return
	for f in DirAccess.get_files_at(folder):
		if f.begins_with(OWN_PREFIX) and not text.contains(f):
			DirAccess.remove_absolute(folder.path_join(f))


## A file name a source may use for a picture (Contract.PICTURE_PATTERN).
static func safe(file: String) -> bool:
	var re := RegEx.create_from_string("^%s$" % Contract.PICTURE_PATTERN)
	return re.search(file) != null


## How wsd frames a `width` x `height` pixel picture whose longer side is `size`
## metres: {cells (the opening, in cubes), border (cubes), part (what shows of the
## picture, 0 to 1: the rest is cut off evenly)}.
static func fit(width: int, height: int, size: float, framed: bool) -> Dictionary:
	var wide := size
	var tall := size
	if width >= height:
		tall = size * height / width
	else:
		wide = size * width / height
	var cells := Vector2i(_even(wide), _even(tall))
	var part := Rect2(0, 0, 1, 1)
	var a := width * cells.y
	var b := cells.x * height
	if a > b:
		part = Rect2((1.0 - float(b) / a) * 0.5, 0, float(b) / a, 1)
	elif a < b:
		part = Rect2(0, (1.0 - float(a) / b) * 0.5, 1, float(a) / b)
	return {cells = cells, border = maxi(1, _half_even(maxi(cells.x, cells.y) / 20.0)) if framed else 0, part = part}


static func _even(metres: float) -> int:
	return maxi(2, 2 * _half_even(metres / (2.0 * FRAME_VOXEL)))


## Rounds halves to the even number, as wsd does.
static func _half_even(v: float) -> int:
	var low := floori(v)
	if v - low == 0.5:
		return low + (low & 1)
	return roundi(v)


## Text for people, in their language (static code has no tr()).
static func translate(s: String) -> String:
	return TranslationServer.translate(s)
