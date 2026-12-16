class_name DeepLinks
extends Node
## webspace:// links from the OS (build plan M3.6). Emits `opened` for each
## link that arrives while the app runs; the link the app was started with
## is in `launch_link` (main.gd opens it instead of the home space).
##
## Per OS:
##   Windows: the link is a command-line argument. register_windows_handler()
##     writes the per-user URL protocol keys (HKCU, no admin rights) on start,
##     so an installer is not required; it rewrites them only when the exe
##     path changed.
##   Android: the export adds an intent filter (addons/webspace_export); the
##     link is the activity intent's data, read through AndroidRuntime at
##     start and on every resume (a new intent replaces the old one).
##   iOS: the export adds CFBundleURLTypes; the native DeepLinkInbox
##     (bindings/src/platform/deep_links_ios.mm) queues links from the
##     UIApplication/UIScene callbacks and this node drains it.

signal opened(url: String)

const SCHEME := "webspace"
const MAX_LENGTH := 2048

## The link the app was launched with, or "".
var launch_link := ""

var _last_android_link := ""


func _ready() -> void:
	launch_link = _first(_pending_links())
	if OS.has_feature("windows") and OS.has_feature("template"):
		WorkerThreadPool.add_task(register_windows_handler)
	if OS.has_feature("ios"):
		# UIScene may deliver a link after the resume notification; a cheap
		# poll of the native inbox catches it.
		var t := Timer.new()
		t.wait_time = 0.5
		t.autostart = true
		t.timeout.connect(func() -> void:
			for url in _pending_links():
				opened.emit(url))
		add_child(t)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		for url in _pending_links():
			opened.emit(url)


## True for a webspace:// link this client should try to open.
static func is_deep_link(text: String) -> bool:
	return text.length() <= MAX_LENGTH and text.to_lower().begins_with(SCHEME + "://")


func _pending_links() -> PackedStringArray:
	var out := PackedStringArray()
	if OS.has_feature("android"):
		var link := _android_intent_link()
		# The same intent stays attached to the activity across resumes.
		if link != "" and link != _last_android_link:
			_last_android_link = link
			out.append(link)
	if ClassDB.class_exists("DeepLinkInbox"):
		out.append_array(ClassDB.class_call_static("DeepLinkInbox", "take"))
	var valid := PackedStringArray()
	for url in out:
		if is_deep_link(url):
			valid.append(url)
	return valid


func _first(links: PackedStringArray) -> String:
	for i in range(1, links.size()):
		opened.emit.call_deferred(links[i])
	return links[0] if not links.is_empty() else ""


func _android_intent_link() -> String:
	if not Engine.has_singleton("AndroidRuntime"):
		return ""
	var activity = Engine.get_singleton("AndroidRuntime").getActivity()
	if activity == null:
		return ""
	var intent = activity.getIntent()
	if intent == null:
		return ""
	var data = intent.getDataString()
	return str(data) if data != null else ""


## Windows: point HKCU\Software\Classes\webspace at this executable. Runs on
## a worker thread (it starts reg.exe); safe to call on every start.
static func register_windows_handler() -> void:
	var exe := OS.get_executable_path().replace("/", "\\")
	var key := "HKCU\\Software\\Classes\\" + SCHEME
	var command := "\"%s\" \"%%1\"" % exe
	var out := []
	OS.execute("reg", ["query", key + "\\shell\\open\\command", "/ve"], out, true)
	if out.size() > 0 and String(out[0]).contains(command):
		return
	for args: Array in [
		["add", key, "/ve", "/d", "URL:3D Webspace", "/f"],
		["add", key, "/v", "URL Protocol", "/d", "", "/f"],
		["add", key + "\\DefaultIcon", "/ve", "/d", "\"%s\",0" % exe, "/f"],
		["add", key + "\\shell\\open\\command", "/ve", "/d", command, "/f"],
	]:
		if OS.execute("reg", args, [], true) != 0:
			push_warning("webspace:// handler not registered: reg %s failed" % " ".join(args))
			return
