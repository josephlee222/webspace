extends RefCounted
## Free local ports for the servers tests start (wsd, TinyHttpServer).
## `build.py test gut --shards N` runs N GUT processes at once; each gets its
## own port range through WEBSPACE_TEST_PORT_OFFSET, so two shards never pick
## the same port between the check here and the server's bind.

static func offset() -> int:
	return int(OS.get_environment("WEBSPACE_TEST_PORT_OFFSET"))


## The first port from start (plus this shard's offset) that is free now.
static func pick(start: int, count: int = 200) -> int:
	var s := TCPServer.new()
	var first := start + offset()
	for p in range(first, first + count):
		if s.listen(p, "127.0.0.1") == OK:
			s.stop()
			return p
	return 0
