class_name FilePicker
extends RefCounted
## Lets the person pick one file to open and reads it, or pick where to save
## one and writes it (`save`).
##
## The OS's own picker where Godot has one (DisplayServer native file dialog:
## Android's document picker, Windows, macOS, Linux portals, iOS where
## available), the browser's in a web page (WebPage); elsewhere Godot's
## FileDialog. The bytes are read on a worker
## thread, after a size check, so a huge file is refused unread.
##
##     var picked := await FilePicker.new().pick("Choose an avatar", ["vrm", "glb"], 64 << 20)
##     if picked.ok: use(picked.bytes)
##
## Android's picker filters by MIME type: give `mimes` ("image/png,image/jpeg")
## where the kinds have one. Without it (.vrm) it shows every file, and the
## caller checks what it got.

## Internal: the picker or the read finished.
signal finished_step(result: Dictionary)

## Tests (and platforms without any picker) swap this: func(title,
## extensions) -> path, "" when cancelled. Awaited.
static var chooser: Callable
## The same for save: func(title, file_name, extensions) -> path.
static var save_chooser: Callable

var _keep: FilePicker
var _task := -1


## {ok, cancelled, name, path, bytes, too_large, error}. `from` is the folder
## the picker opens in, where the OS lets the app say.
func pick(title: String, extensions: PackedStringArray, max_bytes: int, from := OS.SYSTEM_DIR_DOWNLOADS,
		mimes := "") -> Dictionary:
	if WebPage.hosted() and not chooser.is_valid():
		return await WebPage.pick_file(extensions, max_bytes)
	_keep = self
	var path := ""
	if chooser.is_valid():
		path = await chooser.call(title, extensions)
	else:
		path = await _choose(title, extensions, "", from, mimes)
	var out := {ok = false, cancelled = path == "", name = path.get_file(), path = path, bytes = PackedByteArray(),
		too_large = false, error = ""}
	if path != "":
		_task = WorkerThreadPool.add_task(_read.bind(path, max_bytes, out), false, "file picker read")
		await finished_step
	_keep = null
	return out


## Asks where to save `bytes` (suggesting `file_name`) and writes them
## there: {ok, cancelled, path, error}. The files are small (a backup),
## so the write is not threaded.
func save(title: String, file_name: String, extensions: PackedStringArray, bytes: PackedByteArray) -> Dictionary:
	if WebPage.hosted() and not save_chooser.is_valid():
		WebPage.save_file(file_name, bytes)
		return {ok = true, cancelled = false, path = file_name, error = ""}
	_keep = self
	var path := ""
	if save_chooser.is_valid():
		path = await save_chooser.call(title, file_name, extensions)
	else:
		path = await _choose(title, extensions, file_name)
	_keep = null
	var out := {ok = false, cancelled = path == "", path = path, error = ""}
	if path == "":
		return out
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		out.error = error_string(FileAccess.get_open_error())
		return out
	out.ok = f.store_buffer(bytes)
	f.close()
	if not out.ok:
		out.error = "write failed"
	return out


## save_as: "" opens a file; a name saves one under that name.
func _choose(title: String, extensions: PackedStringArray, save_as := "", from := OS.SYSTEM_DIR_DOWNLOADS,
		mimes := "") -> String:
	var filters := PackedStringArray()
	if mimes != "" or not OS.has_feature("android"):
		var globs := PackedStringArray()
		for e in extensions:
			globs.append("*." + e)
		filters.append(";".join([", ".join(globs), title] + ([mimes] if mimes != "" else [])))
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		var mode := DisplayServer.FILE_DIALOG_MODE_SAVE_FILE if save_as != "" else DisplayServer.FILE_DIALOG_MODE_OPEN_FILE
		var err := DisplayServer.file_dialog_show(title, OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS if save_as != ""
			else from), save_as, false, mode, filters, _on_native)
		if err == OK:
			var picked: Dictionary = await finished_step
			return picked.path
	return await _engine_dialog(title, filters, save_as, from)


func _on_native(status: bool, paths: PackedStringArray, _filter: int) -> void:
	# Some platforms call back off the main thread: hop over.
	finished_step.emit.call_deferred({path = paths[0] if status and not paths.is_empty() else ""})


## Godot's own dialog, for platforms with no native one.
func _engine_dialog(title: String, filters: PackedStringArray, save_as := "", from := OS.SYSTEM_DIR_DOWNLOADS) -> String:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return ""
	var dialog := FileDialog.new()
	dialog.title = title
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE if save_as != "" else FileDialog.FILE_MODE_OPEN_FILE
	dialog.use_native_dialog = false
	dialog.filters = filters
	dialog.current_dir = OS.get_system_dir(from)
	if save_as != "":
		dialog.current_file = save_as
	dialog.file_selected.connect(func(p: String) -> void: finished_step.emit({path = p}))
	dialog.canceled.connect(func() -> void: finished_step.emit({path = ""}))
	tree.root.add_child(dialog)
	dialog.popup_centered_ratio(0.7)
	var picked: Dictionary = await finished_step
	dialog.queue_free()
	return picked.path


# Worker thread.
func _read(path: String, max_bytes: int, out: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		out.error = error_string(FileAccess.get_open_error())
	elif f.get_length() > max_bytes:
		out.too_large = true
	else:
		out.bytes = f.get_buffer(f.get_length())
		out.ok = true
	_read_done.call_deferred(out)


func _read_done(out: Dictionary) -> void:
	Workers.wait(_task)
	_task = -1
	finished_step.emit(out)
