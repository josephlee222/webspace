extends RefCounted
## A minimal HTTP/1.1 file server for tests: GET only, serves an in-memory
## map of path -> PackedByteArray, honours "Range: bytes=N-", closes each
## connection after one response. Call poll() every frame.

var routes := {}  # path -> PackedByteArray
var requests: Array[Dictionary] = []  # {path, headers}
var port := 0

var _server := TCPServer.new()
var _peers: Array[StreamPeerTCP] = []
var _buffers := {}  # peer -> String


func start() -> bool:
	for p in range(18700, 18800):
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
	var headers := {}
	for i in range(1, lines.size()):
		var c := lines[i].find(":")
		if c > 0:
			headers[lines[i].substr(0, c).to_lower()] = lines[i].substr(c + 1).strip_edges()
	requests.append({"path": path, "headers": headers})
	if not routes.has(path):
		peer.put_data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_utf8_buffer())
		return
	var body: PackedByteArray = routes[path]
	var status := "200 OK"
	var extra := ""
	var from := 0
	if headers.has("range"):
		from = int(String(headers["range"]).trim_prefix("bytes=").trim_suffix("-"))
		status = "206 Partial Content"
		extra = "Content-Range: bytes %d-%d/%d\r\n" % [from, body.size() - 1, body.size()]
	var part := body.slice(from)
	var head := "HTTP/1.1 %s\r\nContent-Length: %d\r\n%sConnection: close\r\n\r\n" % [status, part.size(), extra]
	peer.put_data(head.to_utf8_buffer())
	peer.put_data(part)


func _drop(peer: StreamPeerTCP) -> void:
	peer.disconnect_from_host()
	_peers.erase(peer)
	_buffers.erase(peer)
