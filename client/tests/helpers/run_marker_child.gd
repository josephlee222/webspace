extends SceneTree
## A second app process for test_crash_reporter: holds a RunMarker in the
## folder given as `-- --marker-dir=PATH` until it is killed.

var _marker: RunMarker


func _initialize() -> void:
	var dir := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--marker-dir="):
			dir = arg.trim_prefix("--marker-dir=")
	_marker = RunMarker.create(dir) if dir != "" else null
	print("run_marker_child: %s" % (_marker.path if _marker else "no marker"))
