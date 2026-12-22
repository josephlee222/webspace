extends GutTest
## Handing the app's key for a server to a browser through that server's
## one-time codes, against a real wsd (WSD_BIN): both sides end with the same
## key, a code works once, and nobody else can use what passes through.

const WsdProcess := preload("res://tests/helpers/wsd_process.gd")

var _wsd := WsdProcess.new()
var _running := false


func before_all() -> void:
	_running = _wsd.start({"readme.txt": "no spaces"})


func after_all() -> void:
	_wsd.stop()


func _origin() -> String:
	return "http://127.0.0.1:%d" % _wsd.port


func _handover() -> Handover:
	var h := Handover.new()
	add_child_autofree(h)
	return h


func _key(fill: int) -> PackedByteArray:
	var key := PackedByteArray()
	key.resize(IdentityStore.SEED_BYTES)
	key.fill(fill)
	return key


func test_the_browser_gets_the_apps_key_once() -> void:
	if not _running:
		pending("WSD_BIN is not set")
		return
	var browser := _handover()
	watch_signals(browser)
	browser.ask(_origin())
	assert_true(await wait_until(func() -> bool: return browser.state == Handover.State.SHOWN, 5.0))
	# Phones open it as webspace://, which is https; this server is plain http.
	var to := Handover.link_of(browser.link)
	assert_eq(to.get("origin", ""), _origin())
	var app := _handover()
	assert_eq(await app.give(to, _key(5), "Ada", "cy"), "")
	assert_eq(await app.give(to, _key(6), "Eve", "bo"), "used", "a code works once")
	assert_true(await wait_for_signal(browser.received, 6.0))
	var who: Dictionary = get_signal_parameters(browser, "received")[0]
	assert_eq(who, {seed = _key(5), name = "Ada", avatar = "cy"})
	assert_eq(browser.state, Handover.State.OFF)
	assert_ne(await app.give(to, _key(6), "Eve", "bo"), "", "nor after it was read")
	await wait_process_frames(1)  # out of the request's signal before the nodes go


func test_no_server_no_code() -> void:
	var h := _handover()
	h.ask("http://127.0.0.1:9")
	assert_true(await wait_until(func() -> bool: return h.state == Handover.State.FAILED, 5.0))
	assert_eq(h.link, "")
	var to := {origin = "http://127.0.0.1:9", id = "A".repeat(22), key = _key(1)}
	assert_eq(await h.give(to, _key(2), "Ada", "ada"), "network")
	await wait_process_frames(1)


func test_a_code_nobody_uses_is_renewed_a_few_times() -> void:
	var asked := [0]
	Handover.fake = func(method: int, _url: String, _body: String, _word: String) -> Dictionary:
		if method == HTTPClient.METHOD_POST:
			asked[0] += 1
			return PeopleApi.answer(201, JSON.stringify({id = "A".repeat(22), read = "word", expires_in = 120}))
		return PeopleApi.answer(404, "{\"error\": \"gone\"}")
	var h := _handover()
	h.poll_s = 0.02
	h.ask("https://a.example")
	assert_true(await wait_until(func() -> bool: return h.state == Handover.State.OVER, 5.0))
	assert_eq(asked[0], Handover.RENEWALS)
	h.ask("https://a.example")
	assert_eq(h.state, Handover.State.SHOWN, "asked for again")
	h.stop()
	assert_eq(h.link, "")
	Handover.fake = Callable()


func test_links_are_checked() -> void:
	var code := "A".repeat(22) + Handover.to_url64(_key(9))
	assert_eq(Handover.link_of("webspace://a.example/_link/" + code).origin, "https://a.example")
	assert_eq(Handover.link_of("https://a.example/_link/" + code).key, _key(9))
	for bad: String in ["a.example/_link/" + code, "webspace://a.example/plaza/_link/" + code, "webspace://a.example/_link/",
			"webspace://a.example/_link/" + code.left(50), "webspace://a.example/_link/" + code + "A",
			"webspace://a.example/_link/" + code.replace("A", "%"), "webspace://a.example/plaza"]:
		assert_eq(Handover.link_of(bad), {}, bad)


func test_only_a_whole_message_counts() -> void:
	var good := {format = Handover.FORMAT, seed = Marshalls.raw_to_base64(_key(3)), name = "Ada", avatar = "ada"}
	assert_eq(Handover.read(JSON.stringify(good).to_utf8_buffer()).seed, _key(3))
	good.seed = "AAAA"
	assert_eq(Handover.read(JSON.stringify(good).to_utf8_buffer()), {})
	assert_eq(Handover.read("nonsense".to_utf8_buffer()), {})
	assert_eq(Handover.read(PackedByteArray()), {})


func test_qr_code_is_a_square() -> void:
	var modules: PackedByteArray = ClassDB.class_call_static("WebspaceIdentity", "qr_code", "https://a.example/_link/x")
	var side := int(sqrt(modules.size()))
	assert_eq(side * side, modules.size())
	assert_eq(modules.slice(0, 8), PackedByteArray([1, 1, 1, 1, 1, 1, 1, 0]), "a finder pattern in the corner")
