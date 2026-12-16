extends GutTest
## CrashReporter (plan M6.9): a run that ends without a clean exit leaves a
## report on the next start; reports go only to the user's own server, and
## only when they turned that on. build.py crash-test covers a real crash.

var _root := ""
var _wsd_pid := -1
var _port := 0


func before_each() -> void:
	_root = OS.get_user_data_dir().path_join("test_crash_%d" % randi())
	DirAccess.make_dir_recursive_absolute(_root.path_join("logs"))


func after_each() -> void:
	_remove(_root)


func after_all() -> void:
	if _wsd_pid > 0:
		OS.kill(_wsd_pid)


func _reporter() -> CrashReporter:
	var r := CrashReporter.new()
	r.dir = _root.path_join("crash")
	r.logs_dir = _root.path_join("logs")
	r.settings_path = _root.path_join("settings.cfg")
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
	# Godot renames the last run's godot.log at start-up; the newest wins.
	_write(_root.path_join("logs/godot2026-12-16T10.00.00.log"), "older run\n")
	_write(_root.path_join("logs/godot2026-12-17T09.30.00.log"), "webspace: space ready\nProgram crashed with signal 11\n")
	_write(_root.path_join("logs/godot.log"), "this run\n")
	watch_signals(r)
	var path := r.start()  # the app was killed: the marker is still there
	assert_ne(path, "", "a report is saved")
	assert_signal_emitted(r, "report_saved")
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
	assert_ne(_reporter().start(), "", "killed while in front: a report")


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
