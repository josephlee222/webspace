class_name RunMarker
extends RefCounted
## A file that says "this app run is still going", held under an OS file
## lock (WebspaceRunLock, core RunLock) that the OS lets go of when the
## process ends, however it ends (v0.3.1 M19.25). So a marker whose lock is
## free was left by a run that did not exit cleanly, and a marker whose lock
## is held belongs to another app instance sharing this user folder (a
## second desktop window, a test run) that is still running.
##
## Each run's marker has its own name (process id and a random part), so
## instances never share one. Windows, Linux, macOS, Android and iOS all
## lock the same way from here; the OS calls live in the core library.
##
##   var mine := RunMarker.create(dir)        # this run
##   var gone := RunMarker.claim_orphans(dir)  # runs that ended abruptly
##   mine.finish()                             # clean exit

const PREFIX := "run-"
const SUFFIX := ".lock"

var path := ""
var _lock: WebspaceRunLock


## Creates and locks a new marker in `dir`; null when the OS refused.
static func create(dir: String) -> RunMarker:
	var marker := RunMarker.new()
	var tag := Crypto.new().generate_random_bytes(3).hex_encode()
	marker.path = dir.path_join("%s%d-%s%s" % [PREFIX, OS.get_process_id(), tag, SUFFIX])
	marker._lock = WebspaceRunLock.new()
	if not marker._lock.acquire(ProjectSettings.globalize_path(marker.path)):
		return null
	return marker


## Paths of the markers in `dir` left by runs that are gone. Each one is
## claimed (deleted) before it is listed, so when two instances start at
## once only one of them reports it.
static func claim_orphans(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if not (f.begins_with(PREFIX) and f.ends_with(SUFFIX)):
			continue
		var p := dir.path_join(f)
		var probe := WebspaceRunLock.new()
		if not probe.acquire(ProjectSettings.globalize_path(p)):
			continue  # another instance that is still running
		if DirAccess.remove_absolute(p) == OK:
			out.append(p)
		probe.release()
	return out


## True when a running instance holds the marker at `p`.
static func is_live(p: String) -> bool:
	return WebspaceRunLock.busy(ProjectSettings.globalize_path(p))


func is_held() -> bool:
	return _lock != null and _lock.is_held()


## A clean end: deletes the marker while still holding its lock (so no
## other instance can take it for an orphan in between), then lets go.
func finish() -> void:
	if _lock == null:
		return
	DirAccess.remove_absolute(path)
	_lock.release()
	_lock = null


## What the OS does when the process dies: lets go of the lock and leaves
## the file behind. Tests use it to stand in for a kill.
func abandon() -> void:
	if _lock:
		_lock.release()
		_lock = null
