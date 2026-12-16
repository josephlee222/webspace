extends GutTest
## M3.6: webspace:// links reach the runtime. The OS side (Windows registry,
## Android intent filter, iOS URL types) is checked by hand on devices; here
## the shared path: native inbox -> DeepLinks -> opened.


func test_is_deep_link() -> void:
	assert_true(DeepLinks.is_deep_link("webspace://example.com/plaza#fountain"))
	assert_true(DeepLinks.is_deep_link("WebSpace://example.com/"))
	assert_false(DeepLinks.is_deep_link("https://example.com/plaza"))
	assert_false(DeepLinks.is_deep_link("webspace:/x"))
	assert_false(DeepLinks.is_deep_link("webspace://" + "a".repeat(DeepLinks.MAX_LENGTH)))


func test_launch_link_and_later_links() -> void:
	DeepLinkInbox.take()  # start empty
	DeepLinkInbox.push("webspace://a.example/one")
	DeepLinkInbox.push("https://not-a-deep-link.example/")
	var links := DeepLinks.new()
	add_child_autofree(links)
	assert_eq(links.launch_link, "webspace://a.example/one", "the first link is the launch link")

	watch_signals(links)
	DeepLinkInbox.push("webspace://b.example/two")
	links.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	assert_signal_emitted_with_parameters(links, "opened", ["webspace://b.example/two"])
	assert_eq(DeepLinkInbox.take().size(), 0, "drained")


func test_inbox_caps_pending_links() -> void:
	DeepLinkInbox.take()
	for i in 40:
		DeepLinkInbox.push("webspace://x.example/%d" % i)
	DeepLinkInbox.push("webspace://" + "y".repeat(4000))
	var got := DeepLinkInbox.take()
	assert_eq(got.size(), 16)
	assert_eq(got[0], "webspace://x.example/0")


func test_main_opens_a_deep_link() -> void:
	DeepLinkInbox.take()
	var main: Node = load("res://shell/main.tscn").instantiate()
	add_child_autofree(main)
	var links: DeepLinks = main.get_node("DeepLinks")
	watch_signals(main.runtime)
	links.opened.emit("webspace://127.0.0.1:1/nowhere")
	assert_eq(main.shell.address.text, "webspace://127.0.0.1:1/nowhere")
	assert_signal_emitted(main.runtime, "state_changed", "the runtime started opening it")
