class_name DebugLog
extends Logger
## Keeps the last MAX_LINES lines of the engine log for the debug menu's Log
## tab and the copied report (plan M6.17). The engine calls the logger from
## any thread, so the lines sit behind a Mutex. Installed once for the whole
## app by main (install()), so start-up lines are kept too.

const MAX_LINES := 200
const KINDS := ["ERROR", "WARNING", "SCRIPT ERROR", "SHADER ERROR"]

static var shared: DebugLog

## Bumped on every new line, so readers redraw only on change.
var version := 0
var _lines := PackedStringArray()
var _mutex := Mutex.new()


static func install() -> DebugLog:
	if shared == null:
		shared = DebugLog.new()
		OS.add_logger(shared)
	return shared


static func uninstall() -> void:
	if shared:
		OS.remove_logger(shared)
		shared = null


func _log_message(message: String, error: bool) -> void:
	add(("! " if error else "") + message.strip_edges(false, true))


func _log_error(function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	var what := rationale if rationale != "" else code
	add("%s: %s (%s:%d %s)" % [KINDS[clampi(error_type, 0, KINDS.size() - 1)], what, file.get_file(), line, function])


func add(line: String) -> void:
	_mutex.lock()
	for part in line.split("\n"):
		_lines.append(part)
	if _lines.size() > MAX_LINES:
		_lines = _lines.slice(_lines.size() - MAX_LINES)
	version += 1
	_mutex.unlock()


func lines() -> PackedStringArray:
	_mutex.lock()
	var out := _lines.duplicate()
	_mutex.unlock()
	return out
