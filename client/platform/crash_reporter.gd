class_name CrashReporter
extends Node
## Crash and error reports (plan M6.9), kept on this device. Nothing is sent
## unless the user turns on "Send crash reports" in Settings and names a
## server of their own; there is no central service.
##
## How a crash is noticed: each run keeps a marker file (RunMarker) under
## an OS lock while it runs, and removes it on a clean exit and while the
## app is in the background (the OS may close a paused app; that is not a
## crash). A marker found at start-up whose lock is free means a run ended
## abruptly; one whose lock is held is another instance that is still
## running (two windows, a test run), not a crash. The report gets the end
## of the last run's log (Godot keeps the last few in user://logs, see
## project.godot).
##
## Registered as the CrashReports autoload, so it runs before anything else
## can crash. `-- --crash-test` crashes on purpose (build.py crash-test).

signal report_saved(path: String)
signal upload_finished(sent: int, failed: int)

const DIR := "user://crash"
const MAX_REPORTS := 10
const LOG_TAIL_BYTES := 64 * 1024
## wsd stores reports POSTed here when its [crash] section enables it.
const UPLOAD_PATH := "/api/crash"
## The single unlocked marker of 0.3.0 and older; found at start-up, it
## counts as an unclean exit once.
const LEGACY_MARKER := "running"
## Log lines Godot's crash handler writes.
const CRASH_SIGNS: Array[String] = ["Program crashed", "CrashHandlerException", "Dumping the backtrace"]

## Folders, and settings file; tests point them elsewhere.
var dir := DIR
var logs_dir := "user://logs"
var settings_path := UserSettings.PATH
var uploading := false
var _settings_bound := false
var _marker: RunMarker


func _init() -> void:
	name = "CrashReports"


func _ready() -> void:
	start()
	if "--crash-test" in OS.get_cmdline_user_args():
		print("webspace: crashing on purpose (--crash-test)")
		OS.crash("forced crash test (--crash-test)")
	if UserSettings.get_value(UserSettings.CRASH_REPORTS, settings_path):
		upload_pending()


## Settings > About: sending crash reports, and where. Once per reporter.
func bind_settings() -> void:
	if _settings_bound:
		return
	_settings_bound = true
	for key: String in [UserSettings.CRASH_REPORTS, UserSettings.CRASH_SERVER]:
		Settings.on(key, func(_v: Variant) -> void: upload_pending())


func _exit_tree() -> void:
	clear_marker()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			clear_marker()
		NOTIFICATION_APPLICATION_RESUMED:
			write_marker()


## Saves a report if the last run did not end cleanly, then marks this run.
func start() -> String:
	DirAccess.make_dir_recursive_absolute(dir)
	var saved := ""
	if _left_unclean():
		saved = save_report("unclean_exit", _previous_log())
	write_marker()
	return saved


func write_marker() -> void:
	if _marker == null:
		_marker = RunMarker.create(dir)


func clear_marker() -> void:
	if _marker:
		_marker.finish()
		_marker = null


## This run's marker is in place and locked.
func has_marker() -> bool:
	return _marker != null and _marker.is_held()


## Stands in for the OS ending this process abruptly: the marker stays but
## its lock goes (tests).
func simulate_kill() -> void:
	if _marker:
		_marker.abandon()
		_marker = null


## Writes a report with `reason` and `log` (the end of a log) and returns
## its path. Keeps the newest MAX_REPORTS.
func save_report(reason: String, log_text: String) -> String:
	var report := build_report(reason, log_text)
	var path := dir.path_join("report-%s.json" % report.id)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("crash report: cannot write %s" % path)
		return ""
	f.store_string(JSON.stringify(report, "\t"))
	f.close()
	_trim()
	print("webspace: crash report saved %s" % path)
	report_saved.emit(path)
	return path


func build_report(reason: String, log_text: String) -> Dictionary:
	var crashed := false
	for mark in CRASH_SIGNS:
		if mark in log_text:
			crashed = true
			break
	var info := Engine.get_version_info()
	return {
		"id": "%d-%04d" % [Time.get_unix_time_from_system(), randi() % 10000],
		"time": Time.get_datetime_string_from_system(true) + "Z",
		"reason": reason,
		"crashed": crashed,
		"app_version": str(ProjectSettings.get_setting("application/config/version", "dev")),
		"godot": info.string,
		"os": OS.get_name(),
		"os_version": OS.get_version(),
		"model": OS.get_model_name(),
		"processor": OS.get_processor_name(),
		"renderer": str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "")),
		"log": log_text.right(LOG_TAIL_BYTES),
	}


## Saved reports, oldest first.
func reports() -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(dir):
		if f.begins_with("report-") and f.ends_with(".json"):
			out.append(dir.path_join(f))
	out.sort()
	return out


func clear_reports() -> void:
	for p in reports():
		DirAccess.remove_absolute(p)


## The report server's upload URL, from Settings ("" when unset or invalid).
func upload_url() -> String:
	var server := String(UserSettings.get_value(UserSettings.CRASH_SERVER, settings_path)).strip_edges()
	if server == "":
		return ""
	if not server.contains("://"):
		server = "https://" + server
	if not (server.begins_with("https://") or server.begins_with("http://")):
		return ""
	return server.trim_suffix("/") + UPLOAD_PATH


## Sends every saved report to the user's server (when they turned it on),
## one at a time on HTTPRequest's worker thread; sent reports are deleted.
func upload_pending() -> void:
	var url := upload_url()
	if uploading or url == "" or not UserSettings.get_value(UserSettings.CRASH_REPORTS, settings_path):
		return
	uploading = true
	var sent := 0
	var failed := 0
	for path in reports():
		var body := FileAccess.get_file_as_string(path)
		var http := HTTPRequest.new()
		http.use_threads = true
		http.timeout = 20.0
		add_child(http)
		if http.request(url, ["Content-Type: application/json"], HTTPClient.METHOD_POST, body) != OK:
			http.queue_free()
			failed += 1
			break
		var res: Array = await http.request_completed
		http.queue_free()
		var code: int = res[1]
		if res[0] == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300:
			DirAccess.remove_absolute(path)
			sent += 1
		else:
			failed += 1
			break  # the server is down or refuses: try again next start
	uploading = false
	upload_finished.emit(sent, failed)


## Claims the markers of runs that ended without a clean exit; true if any.
func _left_unclean() -> bool:
	var found := not RunMarker.claim_orphans(dir).is_empty()
	var legacy := dir.path_join(LEGACY_MARKER)
	if FileAccess.file_exists(legacy):
		DirAccess.remove_absolute(legacy)
		found = true
	return found


## The end of the previous run's log: Godot renames the last godot.log to
## godot<date>.log at start-up, so it is the newest of those.
func _previous_log() -> String:
	var newest := ""
	for f in DirAccess.get_files_at(logs_dir):
		if f.begins_with("godot") and f.ends_with(".log") and f != "godot.log" and f > newest:
			newest = f
	if newest == "":
		return ""
	var f := FileAccess.open(logs_dir.path_join(newest), FileAccess.READ)
	if f == null:
		return ""
	f.seek(maxi(0, f.get_length() - LOG_TAIL_BYTES))
	return f.get_buffer(LOG_TAIL_BYTES).get_string_from_utf8()


func _trim() -> void:
	var all := reports()
	for i in maxi(0, all.size() - MAX_REPORTS):
		DirAccess.remove_absolute(all[i])
