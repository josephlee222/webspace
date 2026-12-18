extends RefCounted
## A minimal HTTP/1.1 file server for tests: GET only, serves an in-memory
## map of path -> PackedByteArray, honours "Range: bytes=N-", closes each
## connection after one response. Call poll() every frame.

const FreePorts := preload("res://tests/helpers/free_ports.gd")

var routes := {}  # path -> PackedByteArray
var headers := {}  # path -> extra header lines, each ending in \r\n
var redirects := {}  # path -> absolute URL, answered with 307
var requests: Array[Dictionary] = []  # {path, headers}
var port := 0

var _server := TCPServer.new()
var _peers: Array[StreamPeerTCP] = []
var _buffers := {}  # peer -> String


func start() -> bool:
	var first := 18700 + FreePorts.offset()
	for p in range(first, first + 100):
		if _server.listen(p, "127.0.0.1") == OK:
			port = p
			return true
	return false


func stop() -> void:
	for peer in _peers:
		peer.disconnect_from_host()
	_peers.clear()
	_server.stop()


func url(path: String) -> String:
	return "http://127.0.0.1:%d%s" % [port, path]


## Serves a space like wsd: the manifest at `path` (negotiated) and
## `path`/space.json, the scene at `path`/scene.glb.
func add_space(path: String, title: String, scene: PackedByteArray, spawn := "") -> void:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(scene)
	var m := {
		"format": "webspace/1",
		"title": title,
		"scene": {"url": "scene.glb", "sha256": ctx.finish().hex_encode(), "bytes": scene.size()},
	}
	if spawn != "":
		m["spawn"] = spawn
	var body := JSON.stringify(m).to_utf8_buffer()
	var mhead := "Content-Type: application/webspace+json\r\nContent-Location: %s/space.json\r\n" % path
	routes[path] = body
	headers[path] = mhead
	routes[path + "/space.json"] = body
	headers[path + "/space.json"] = mhead
	routes[path + "/scene.glb"] = scene


func count(path: String) -> int:
	var n := 0
	for r in requests:
		n += int(r.path == path)
	return n


func poll() -> void:
	while _server.is_connection_available():
		var peer := _server.take_connection()
		_peers.append(peer)
		_buffers[peer] = ""
	for peer: StreamPeerTCP in _peers.duplicate():
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_drop(peer)
			continue
		var n := peer.get_available_bytes()
		if n > 0:
			_buffers[peer] += peer.get_utf8_string(n)
		var text: String = _buffers[peer]
		if text.contains("\r\n\r\n"):
			_answer(peer, text)
			_drop(peer)


func _answer(peer: StreamPeerTCP, text: String) -> void:
	var lines := text.split("\r\n")
	var path := lines[0].split(" ")[1]
	var req_headers := {}
	for i in range(1, lines.size()):
		var c := lines[i].find(":")
		if c > 0:
			req_headers[lines[i].substr(0, c).to_lower()] = lines[i].substr(c + 1).strip_edges()
	requests.append({"path": path, "headers": req_headers})
	if redirects.has(path):
		var loc: String = redirects[path]
		peer.put_data(("HTTP/1.1 307 Temporary Redirect\r\nLocation: %s\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" % loc).to_utf8_buffer())
		return
	if not routes.has(path):
		peer.put_data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_utf8_buffer())
		return
	var body: PackedByteArray = routes[path]
	var status := "200 OK"
	var extra := ""
	var from := 0
	if req_headers.has("range"):
		from = int(String(req_headers["range"]).trim_prefix("bytes=").trim_suffix("-"))
		status = "206 Partial Content"
		extra = "Content-Range: bytes %d-%d/%d\r\n" % [from, body.size() - 1, body.size()]
	var part := body.slice(from)
	extra += headers.get(path, "")
	var head := "HTTP/1.1 %s\r\nContent-Length: %d\r\n%sConnection: close\r\n\r\n" % [status, part.size(), extra]
	peer.put_data(head.to_utf8_buffer())
	peer.put_data(part)


func _drop(peer: StreamPeerTCP) -> void:
	peer.disconnect_from_host()
	_peers.erase(peer)
	_buffers.erase(peer)
