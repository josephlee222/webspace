class_name SingleInstance
extends Node
## One running app per user on desktop (plan M6.14). The first instance
## listens on a loopback TCP port; a second launch hands its webspace:// link
## (or nothing, to bring the window forward) to the first and quits.
##
## Where the first instance listens is in a lock file in the user's private
## app folder, with a random token that the second launch must send back,
## so other users on the machine (who can reach loopback but not the file)
## can't push links into it. Loopback sockets work the same on Windows,
## macOS and Linux, so no named pipe or OS-specific code is needed; an OS
## IPC channel can replace this behind the same two calls.
##
##   if instance.hand_off(link): quit        # someone else is running
##   instance.become_primary()               # we are; link_received fires

## A second launch sent `address` ("" = just show the window).
signal link_received(address: String)

const LOCK_PATH := "user://instance.cfg"
const MAX_MESSAGE := 4096
const POLL_MS := 50

var lock_path := LOCK_PATH

var _server: TCPServer
var _token := ""
var _thread: Thread
var _running := false


## Desktop OSes, where launching again starts another process.
static func supported() -> bool:
	return OS.has_feature("windows") or OS.has_feature("macos") or OS.has_feature("linuxbsd")


## Sends `address` to a running instance. True when it took it (this process
## should quit); false when no other instance answers.
func hand_off(address: String, timeout_ms := 1500) -> bool:
	var cfg := ConfigFile.new()
	if cfg.load(lock_path) != OK:
		return false
	var port := int(cfg.get_value("instance", "port", 0))
	var token := str(cfg.get_value("instance", "token", ""))
	var pid := int(cfg.get_value("instance", "pid", 0))
	if port <= 0 or token == "" or pid == OS.get_process_id():
		return false
	if pid > 0 and not OS.is_process_running(pid):
		return false  # a stale file from a crash
	var peer := StreamPeerTCP.new()
	if peer.connect_to_host("127.0.0.1", port) != OK:
		return false
	var deadline := Time.get_ticks_msec() + timeout_ms
	while peer.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() < deadline:
		OS.delay_msec(5)
		peer.poll()
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	peer.put_data(("%s\n%s\n" % [token, address.left(DeepLinks.MAX_LENGTH)]).to_utf8_buffer())
	while Time.get_ticks_msec() < deadline:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break  # refused (wrong token) or gone
		if peer.get_available_bytes() >= 3:
			var reply := peer.get_utf8_string(3)
			peer.disconnect_from_host()
			return reply == "ok\n"
		OS.delay_msec(5)
	peer.disconnect_from_host()
	return false


## Starts listening and writes the lock file. False if it can't (the app
## then simply runs without hand-off).
func become_primary() -> bool:
	_server = TCPServer.new()
	if _server.listen(0, "127.0.0.1") != OK:
		_server = null
		return false
	_token = Crypto.new().generate_random_bytes(16).hex_encode()
	var cfg := ConfigFile.new()
	cfg.set_value("instance", "port", _server.get_local_port())
	cfg.set_value("instance", "token", _token)
	cfg.set_value("instance", "pid", OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(lock_path.get_base_dir())
	if cfg.save(lock_path) != OK:
		_server.stop()
		_server = null
		return false
	_running = true
	_thread = Thread.new()
	_thread.start(_serve)
	return true


func is_primary() -> bool:
	return _running


func _exit_tree() -> void:
	stop()


func stop() -> void:
	if not _running:
		return
	_running = false
	_thread.wait_to_finish()
	_server.stop()
	# Only remove the lock file if it is still ours.
	var cfg := ConfigFile.new()
	if cfg.load(lock_path) == OK and str(cfg.get_value("instance", "token", "")) == _token:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(lock_path))


## Worker thread: accepts one short message at a time.
func _serve() -> void:
	while _running:
		if _server.is_connection_available():
			_handle(_server.take_connection())
		else:
			OS.delay_msec(POLL_MS)


func _handle(peer: StreamPeerTCP) -> void:
	var data := PackedByteArray()
	var deadline := Time.get_ticks_msec() + 1000
	while _running and Time.get_ticks_msec() < deadline and data.size() < MAX_MESSAGE:
		peer.poll()
		var n := peer.get_available_bytes()
		if n > 0:
			data.append_array(peer.get_data(mini(n, MAX_MESSAGE - data.size()))[1])
			if data.count(10) >= 2:  # token line and address line
				break
		elif peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break
		else:
			OS.delay_msec(5)
	var lines := data.get_string_from_utf8().split("\n")
	if lines.size() >= 2 and lines[0] == _token:
		var address := lines[1].strip_edges()
		peer.put_data("ok\n".to_utf8_buffer())
		_deliver.call_deferred(address)
	peer.disconnect_from_host()


func _deliver(address: String) -> void:
	link_received.emit(address)
