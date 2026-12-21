extends RefCounted
## A real wsd for room tests: writes space folders into a temporary data
## folder, starts the binary at WSD_BIN on a free port and waits until it
## answers. start() returns false when WSD_BIN is not set (tests skip).
##
##   var wsd := WsdProcess.new()
##   if wsd.start({"room/space.json": "...", "room/scene.glb": bytes}): ...
##   wsd.stop()  # in after_all
##
## With `config` (a file among `files`, such as "wsd.toml") wsd loads it;
## set `port` first when the config or a key needs the address.

const FreePorts := preload("res://tests/helpers/free_ports.gd")

var port := 0
var data := ""
var pid := -1


## files: path in the data folder -> String or PackedByteArray.
func start(files: Dictionary, config := "") -> bool:
	var bin := OS.get_environment("WSD_BIN")
	if bin == "" or not FileAccess.file_exists(bin):
		return false
	data = OS.get_cache_dir().path_join("webspace-gut-wsd-%d" % Time.get_ticks_usec())
	for path: String in files:
		var full := data.path_join(path)
		DirAccess.make_dir_recursive_absolute(full.get_base_dir())
		var f := FileAccess.open(full, FileAccess.WRITE)
		var body: Variant = files[path]
		if body is PackedByteArray:
			f.store_buffer(body)
		else:
			f.store_string(str(body))
		f.close()
	if port == 0:
		port = _free_port()
	var where := ["-config", data.path_join(config)] if config != "" else ["-dir", data]
	pid = OS.create_process(bin, ["serve"] + where + ["-listen", "127.0.0.1:%d" % port])
	for i in 100:
		var c := StreamPeerTCP.new()
		if c.connect_to_host("127.0.0.1", port) == OK:
			for j in 10:
				c.poll()
				if c.get_status() == StreamPeerTCP.STATUS_CONNECTED:
					c.disconnect_from_host()
					return true
				OS.delay_msec(10)
		OS.delay_msec(50)
	return false


func stop() -> void:
	if pid > 0:
		OS.kill(pid)
		pid = -1
	if data != "":
		_remove_dir(data)
		data = ""


## The manifest fields PresenceSync.join() reads, for a space folder.
func manifest(space: String) -> Dictionary:
	var base := "http://127.0.0.1:%d" % port
	return {"url": "%s/%s/space.json" % [base, space], "realtime_session": base + "/api/session"}


static func _free_port() -> int:
	return FreePorts.pick(19300)


static func _remove_dir(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		d.remove(f)
	for sub in d.get_directories():
		_remove_dir(path.path_join(sub))
	DirAccess.remove_absolute(path)
