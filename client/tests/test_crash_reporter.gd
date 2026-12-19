extends GutTest
## CrashReporter (plan M6.9): a run that ends without a clean exit leaves a
## report on the next start; reports go only to the user's own server, and
## only when they turned that on. build.py crash-test covers a real crash.
## Run markers are held under an OS lock (M19.25), so another instance that
## is still running is never taken for a crash.

var _root := ""
var _wsd_pid := -1
var _port := 0
var _child_pid := -1
var _reporters: Array[CrashReporter] = []


func before_each() -> void:
	_root = OS.get_user_data_dir().path_join("test_crash_%d" % randi())
	DirAccess.make_dir_recursive_absolute(_root.path_join("logs"))


func after_each() -> void:
	if _child_pid > 0:
		OS.kill(_child_pid)
		_child_pid = -1
	for r in _reporters:
		r.clear_marker()
		if not r.is_inside_tree():
			r.free()
	_reporters.clear()
	_remove(_root)


func after_all() -> void:
	if _wsd_pid > 0:
		OS.kill(_wsd_pid)


func _reporter() -> CrashReporter:
	var r := CrashReporter.new()
	r.dir = _root.path_join("crash")
	r.logs_dir = _root.path_join("logs")
	r.settings_path = _root.path_join("settings.cfg")
	_reporters.append(r)
	return r


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)


func test_clean_exit_leaves_no_report() -> void:
	var r := _reporter()
	assert_eq(r.start(), "", "first start: nothing to report")
	r.clear_marker()  # a clean exit
	assert_eq(r.start(), "", "no report after a clean exit")
	assert_eq(r.reports().size(), 0)


func test_unclean_exit_leaves_a_report_with_the_log() -> void:
	var r := _reporter()
	r.start()
	r.simulate_kill()  # the app was killed: its marker stays, its lock goes
	# Godot renames the last run's godot.log at start-up; the newest wins.
	_write(_root.path_join("logs/godot2026-12-16T10.00.00.log"), "older run\n")
	_write(_root.path_join("logs/godot2026-12-17T09.30.00.log"), "webspace: space ready\nProgram crashed with signal 11\n")
	_write(_root.path_join("logs/godot.log"), "this run\n")
	var next := _reporter()
	watch_signals(next)
	var path := next.start()  # the next start finds it
	assert_ne(path, "", "a report is saved")
	assert_signal_emitted(next, "report_saved")
	var report: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	assert_eq(report.reason, "unclean_exit")
	assert_true(report.crashed, "the crash handler's line marks a crash")
	assert_string_contains(report.log, "Program crashed")
	assert_false("older run" in String(report.log), "only the last run's log")
	assert_eq(report.app_version, str(ProjectSettings.get_setting("application/config/version")))
	for key in ["time", "os", "model", "godot", "renderer"]:
		assert_true(report.has(key), key)


func test_going_to_the_background_is_not_a_crash() -> void:
	# Android may close a paused app; that must not look like a crash.
	var r := _reporter()
	add_child_autofree(r)  # _ready starts it
	r._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	assert_eq(_reporter().start(), "", "killed while paused: no report")
	r._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	assert_true(r.has_marker(), "back in front: marked again")
	r.simulate_kill()
	assert_ne(_reporter().start(), "", "killed while in front: a report")


func test_another_running_instance_is_not_a_crash() -> void:
	var first := _reporter()
	var second := _reporter()
	assert_eq(first.start(), "")
	assert_eq(second.start(), "", "the first instance still runs: no report")
	assert_eq(_reporter().start(), "", "nor for a third")
	first.clear_marker()
	second.clear_marker()
	assert_eq(_reporter().start(), "", "both closed cleanly")
	assert_eq(first.reports().size(), 0)


func test_a_0_3_0_marker_counts_once() -> void:
	DirAccess.make_dir_recursive_absolute(_root.path_join("crash"))
	_write(_root.path_join("crash").path_join(CrashReporter.LEGACY_MARKER), "1766000000")
	assert_ne(_reporter().start(), "", "the old marker means the last run ended abruptly")
	assert_eq(_reporter().start(), "", "and it is gone after that")


func test_a_killed_app_process_leaves_a_report() -> void:
	# A real second process: the OS, not the app, has to let go of the lock.
	var dir := _root.path_join("crash")
	DirAccess.make_dir_recursive_absolute(dir)
	var args := [
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"-s", "res://tests/helpers/run_marker_child.gd",
		"--", "--marker-dir=" + ProjectSettings.globalize_path(dir),
	]
	_child_pid = OS.create_process(OS.get_executable_path(), args)
	assert_gt(_child_pid, 0, "started a second app process")
	var marker := await _wait_for_child_marker(dir, true)
	assert_ne(marker, "", "the other process holds its marker")
	assert_eq(_reporter().start(), "", "it is running: no report")
	OS.kill(_child_pid)
	_forget_child_app_marker(_child_pid)
	_child_pid = -1
	assert_eq(await _wait_for_child_marker(dir, false), marker, "killed: the lock is gone, the file stays")
	assert_ne(_reporter().start(), "", "killed: a report")


## The child's marker path once its lock is `live` (or "" after 20 s).
func _wait_for_child_marker(dir: String, live: bool) -> String:
	for i in 400:
		for f in DirAccess.get_files_at(dir):
			if f.begins_with(RunMarker.PREFIX) and f.ends_with(RunMarker.SUFFIX):
				var p := dir.path_join(f)
				if p.get_file().begins_with("%s%d-" % [RunMarker.PREFIX, _child_pid]) or not live:
					if RunMarker.is_live(p) == live:
						return p
		await wait_seconds(0.05)
	return ""


## The killed child also ran the CrashReports autoload, whose marker sits in
## this machine's real crash folder: take it away so the next real start
## doesn't report this test's kill.
func _forget_child_app_marker(pid: int) -> void:
	for f in DirAccess.get_files_at(CrashReporter.DIR):
		if f.begins_with("%s%d-" % [RunMarker.PREFIX, pid]):
			DirAccess.remove_absolute(CrashReporter.DIR.path_join(f))


func test_only_the_newest_reports_are_kept() -> void:
	var r := _reporter()
	r.start()
	for i in CrashReporter.MAX_REPORTS + 3:
		r.save_report("test", "line %d" % i)
	assert_eq(r.reports().size(), CrashReporter.MAX_REPORTS)


func test_the_log_is_cut_to_its_end() -> void:
	var r := _reporter()
	var big := "x".repeat(CrashReporter.LOG_TAIL_BYTES * 2) + "END"
	var report := r.build_report("test", big)
	assert_eq(String(report.log).length(), CrashReporter.LOG_TAIL_BYTES)
	assert_true(String(report.log).ends_with("END"))


func test_upload_url_comes_from_settings() -> void:
	var r := _reporter()
	assert_eq(r.upload_url(), "", "no server named")
	for pair: Array in [
		["crash.example.org", "https://crash.example.org/api/crash"],
		["https://crash.example.org/", "https://crash.example.org/api/crash"],
		["http://192.168.1.20:8080", "http://192.168.1.20:8080/api/crash"],
		["ftp://nope", ""],
	]:
		UserSettings.set_value(UserSettings.CRASH_SERVER, pair[0], r.settings_path)
		assert_eq(r.upload_url(), pair[1], pair[0])


func test_nothing_is_sent_unless_turned_on() -> void:
	var r := _reporter()
	add_child_autofree(r)  # _ready starts it
	r.save_report("test", "")
	UserSettings.set_value(UserSettings.CRASH_SERVER, "127.0.0.1:1", r.settings_path)
	r.upload_pending()
	assert_false(r.uploading, "off by default: no request")
	assert_eq(r.reports().size(), 1)


func test_reports_upload_to_wsd_and_are_deleted() -> void:
	var bin := OS.get_environment("WSD_BIN")
	if bin == "" or not FileAccess.file_exists(bin):
		pending("set WSD_BIN to upload to a real wsd")
		return
	var data := _root.path_join("server")
	DirAccess.make_dir_recursive_absolute(data.path_join("spaces"))
	_port = 18950 + randi() % 40
	_write(data.path_join("wsd.toml"), 'listen = "127.0.0.1:%d"\n[crash]\nenabled = true\n' % _port)
	_wsd_pid = OS.create_process(bin, ["serve", "--config", ProjectSettings.globalize_path(data.path_join("wsd.toml"))])
	var up := false
	for i in 100:
		var c := StreamPeerTCP.new()
		if c.connect_to_host("127.0.0.1", _port) == OK:
			c.poll()
			await wait_seconds(0.05)
			c.poll()
			if c.get_status() == StreamPeerTCP.STATUS_CONNECTED:
				up = true
				break
		await wait_seconds(0.05)
	assert_true(up, "wsd started")
	var r := _reporter()
	add_child_autofree(r)  # _ready starts it
	r.save_report("test", "one")
	r.save_report("test", "two")
	UserSettings.set_value(UserSettings.CRASH_REPORTS, true, r.settings_path)
	UserSettings.set_value(UserSettings.CRASH_SERVER, "http://127.0.0.1:%d" % _port, r.settings_path)
	watch_signals(r)
	r.upload_pending()
	await wait_for_signal(r.upload_finished, 10.0)
	assert_signal_emitted_with_parameters(r, "upload_finished", [2, 0])
	assert_eq(r.reports().size(), 0, "sent reports are deleted")
	var stored := DirAccess.get_files_at(data.path_join("crash"))
	assert_eq(stored.size(), 2, "wsd stored both")


func _remove(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_remove(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)
