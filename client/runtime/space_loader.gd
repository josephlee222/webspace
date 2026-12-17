class_name SpaceLoader
extends RefCounted
## Loads a glTF binary scene (.glb) off the main thread.
##
## Parsing and scene generation run on a WorkerThreadPool task. The result is
## handed back on the main thread (deferred), where the caller adds it to the
## tree. One loader runs one load at a time; make another for parallel loads.
##
##     var loader := SpaceLoader.new()
##     var result := await loader.load_glb("/path/scene.glb")
##     if result.ok():
##         add_child(result.root)
##
## Extensions (OMI physics, spawn points, ws:* extras) plug in through
## GLTFDocumentExtension. Godot keeps one global registry for those, so
## load_glb() registers them (once, on the main thread) via GltfExtensions.

signal finished(result: Result)

## Spec limits, checked before and after parsing (spec: Security).
const MAX_SCENE_BYTES := 500 * 1024 * 1024
const MAX_NODES := 100_000


## Outcome of a load. `root` is null on error; the caller owns `root`.
class Result:
	extends RefCounted
	var error: Error = OK
	var message := ""
	var root: Node3D
	var path := ""
	var node_count := 0
	## Wall time from load_glb() to the result, in milliseconds.
	var elapsed_ms := 0.0
	## GLTFState of the parsed file, for extensions that need it (spawns...).
	var state: GLTFState

	func ok() -> bool:
		return error == OK and root != null


## Optional: runs on the worker right after the scene is generated, with
## the Result (root and state set). It may replace r.root, or set r.error
## and r.message; on an error the loader frees whatever root is left.
## Avatars use it to retarget off the main thread (AvatarLibrary).
var process: Callable

var _task_id := -1
var _busy := false
var _started_usec := 0
# Holds a reference to this loader while a task runs, so a caller that drops
# the loader mid-load does not free it under the worker.
var _keep_alive: SpaceLoader
# Set by the worker just before it hands the result to the main thread; only
# read on the main thread once the task has completed.
var _pending: Result


func is_busy() -> bool:
	return _busy


## Starts loading `path` (a filesystem or res:// path) and returns the Result
## when done. Await it, or connect to `finished`.
func load_glb(path: String) -> Result:
	if _busy:
		var r := Result.new()
		r.error = ERR_BUSY
		r.message = "a load is already running"
		r.path = path
		return r
	GltfExtensions.ensure_registered()
	_busy = true
	_keep_alive = self
	_started_usec = Time.get_ticks_usec()
	_task_id = WorkerThreadPool.add_task(_load_on_worker.bind(path), false, "SpaceLoader %s" % path.get_file())
	var tree := Engine.get_main_loop() as SceneTree
	if tree:
		tree.root.tree_exiting.connect(_drain, CONNECT_ONE_SHOT)
	return await finished


# Runs on a worker thread. Touches no node in the scene tree.
func _load_on_worker(path: String) -> void:
	var r := Result.new()
	r.path = path
	_parse(path, r)
	if r.error == OK and process.is_valid():
		process.call(r)
		if r.error != OK and r.root:
			r.root.free()
			r.root = null
	_pending = r
	_deliver.call_deferred(r)


func _parse(path: String, r: Result) -> void:
	var size := _file_size(path)
	if size < 0:
		r.error = ERR_FILE_NOT_FOUND
		r.message = "cannot open %s" % path
		return
	if size > MAX_SCENE_BYTES:
		r.error = ERR_OUT_OF_MEMORY
		r.message = "scene is %d bytes, limit %d" % [size, MAX_SCENE_BYTES]
		return

	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	# Load embedded images as plain ImageTextures. Compressing at load time
	# (Basis) is too slow on phones; spaces ship KTX2 instead (M5.3), which
	# Godot uploads GPU-compressed.
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	# Files packed by tools/pack (M5.3) use EXT_meshopt_compression, which
	# Godot cannot read: core decodes them to a plain GLB first, still on this
	# worker thread. Plain files go straight to Godot's file reader.
	var err := OK
	if _uses_meshopt(path):
		var d := WebspaceGlb.decompress(FileAccess.get_file_as_bytes(path))
		if not d.ok:
			r.error = ERR_INVALID_DATA
			r.message = "mesh decompression failed (%s)" % d.error
			return
		err = doc.append_from_buffer(d.bytes, path.get_base_dir(), state)
	else:
		err = doc.append_from_file(path, state)
	if err != OK:
		r.error = err
		r.message = "glTF parse failed (%s)" % error_string(err)
		return
	if state.get_nodes().size() > MAX_NODES:
		r.error = ERR_OUT_OF_MEMORY
		r.message = "scene has %d nodes, limit %d" % [state.get_nodes().size(), MAX_NODES]
		return
	var root := doc.generate_scene(state) as Node3D
	if root == null:
		r.error = ERR_INVALID_DATA
		r.message = "glTF has no scene"
		return
	root.name = path.get_file().get_basename().validate_node_name()
	r.root = root
	r.state = state
	r.node_count = _count_nodes(root)


func _deliver(r: Result) -> void:
	# Main thread. Collect the task so the pool can reuse its slot.
	if _task_id < 0:
		return  # drained at exit; nobody is waiting any more
	_unhook_exit()
	WorkerThreadPool.wait_for_task_completion(_task_id)
	_pending = null
	_task_id = -1
	_busy = false
	var keep := _keep_alive  # stays alive until this function returns
	_keep_alive = null
	r.elapsed_ms = (Time.get_ticks_usec() - _started_usec) / 1000.0
	finished.emit(r)
	keep = null


# Main thread, when the app quits mid-load. The engine waits for every pool
# task before it shuts down, but generate_scene() on the worker can be blocked
# on RenderingServer calls that only the main thread flushes, so a plain wait
# deadlocks (seen with --quit-after). Keep flushing until the worker finishes,
# then drop the result.
func _drain() -> void:
	_unhook_exit()
	if _task_id < 0:
		return
	while not WorkerThreadPool.is_task_completed(_task_id):
		RenderingServer.force_sync()
		OS.delay_msec(1)
	WorkerThreadPool.wait_for_task_completion(_task_id)
	_task_id = -1
	_busy = false
	if _pending and _pending.root:
		_pending.root.free()
	_pending = null
	_keep_alive = null


func _unhook_exit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree and tree.root.tree_exiting.is_connected(_drain):
		tree.root.tree_exiting.disconnect(_drain)


## Reads only the GLB header and JSON chunk.
static func _uses_meshopt(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 20:
		return false
	f.seek(12)
	var json_len := f.get_32()
	if json_len > f.get_length() - 20:
		return false
	f.seek(0)
	return WebspaceGlb.uses_meshopt(f.get_buffer(20 + json_len))


static func _file_size(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return -1
	return f.get_length()


static func _count_nodes(root: Node) -> int:
	var n := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		n += 1
		stack.append_array(node.get_children())
	return n
