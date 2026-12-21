class_name CreatorUpload
extends RefCounted
## Uploads a project's source to its server space by hash (0.4.0 M23-D):
## the manifest of every file (path, SHA-256, size), then only the files
## the server says it lacks, then the manifest again, which makes it the
## space's source. An edit usually sends one .vox file. Hashing and reading
## run on a worker thread.

## Files the server takes (docs/hosting.md): the source's JSON and voxels,
## and the pictures, sounds and avatars a space shows.
const KINDS := ["json", "vox", "png", "jpg", "jpeg", "webp", "wav", "ogg", "mp3", "glb", "vrm", "txt", "md"]
const READ_CHUNK := 1 << 20


## {files: [{path, sha256, size}], bytes, error} for the source in `dir`
## (paths relative to it, "/"-separated, sorted). Runs on any thread.
static func manifest(dir: String) -> Dictionary:
	var files: Array[Dictionary] = []
	var error := _walk(dir, "", files, 0)
	files.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a.path) < String(b.path))
	var total := 0
	for f in files:
		total += int(f.size)
	return {files = files, bytes = total, error = error}


static func _walk(root: String, rel: String, out: Array[Dictionary], depth: int) -> String:
	if depth > 8:
		return translate("Folders nest too deep at %s.") % rel
	var here := root.path_join(rel) if rel != "" else root
	var d := DirAccess.open(here)
	if d == null:
		return translate("Couldn't read %s.") % here
	for f in d.get_files():
		if f.begins_with(".") or f.ends_with(".part") or f.get_extension().to_lower() not in KINDS:
			continue
		var path := rel.path_join(f) if rel != "" else f
		var sha := sha256_file(root.path_join(path))
		if sha == "":
			return translate("Couldn't read %s.") % path
		out.append({path = path, sha256 = sha, size = FileAccess.get_size(root.path_join(path))})
	for sub in d.get_directories():
		if sub.begins_with("."):
			continue
		var err := _walk(root, rel.path_join(sub) if rel != "" else sub, out, depth + 1)
		if err != "":
			return err
	return ""


static func sha256_file(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	while f.get_position() < f.get_length():
		h.update(f.get_buffer(READ_CHUNK))
	return h.finish().hex_encode()


## Uploads `dir` as space `id`'s source on `server`. progress(sent_bytes,
## total_bytes) follows the missing files. The answer of the last call
## (body.source sums it up), or the first that failed.
static func upload(server: CreatorServer, id: String, dir: String, progress := Callable()) -> Dictionary:
	var m: Dictionary = await on_worker(server, manifest.bind(dir))
	if m.error != "":
		return {ok = false, status = 0, error = "local", message = m.error, body = null}
	var files: Array = m.files.map(func(f: Dictionary) -> Dictionary:
		return {path = f.path, sha256 = f.sha256, size = f.size})
	var r := await server.put_files(id, files)
	if not r.ok:
		return r
	var missing: Array = (r.body as Dictionary).get("missing", []) if r.body is Dictionary else []
	if missing.is_empty():
		return r
	var by_sha := {}
	var total := 0
	for f: Dictionary in m.files:
		if f.sha256 in missing and not by_sha.has(f.sha256):
			by_sha[f.sha256] = f
			total += int(f.size)
	var sent := 0
	if progress.is_valid():
		progress.call(0, total)
	for sha: String in by_sha:
		var file := dir.path_join(by_sha[sha].path)
		var bytes: PackedByteArray = await on_worker(server, func() -> PackedByteArray:
			return FileAccess.get_file_as_bytes(file))
		var b := await server.put_blob(id, sha, bytes)
		if not b.ok:
			return b
		sent += bytes.size()
		if progress.is_valid():
			progress.call(sent, total)
	return await server.put_files(id, files)


## Runs `job` on a worker thread and answers its result; `node` (in the
## tree) waits frames meanwhile.
static func on_worker(node: Node, job: Callable) -> Variant:
	var out := [null]
	var task := WorkerThreadPool.add_task(func() -> void: out[0] = job.call(), false, "creator upload")
	while not WorkerThreadPool.is_task_completed(task):
		await node.get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	return out[0]


static func translate(text: String) -> String:
	return TranslationServer.translate(text)
