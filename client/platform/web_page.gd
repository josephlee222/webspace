class_name WebPage
extends RefCounted
## The page around the app in a browser (wsd's /_play, server/internal/webapp).
## It belongs to one server: spaces there open in the app, and one on another
## server is a new page. The browser does what a browser does (Back, tabs, the
## address, sharing), so the app shows no controls of its own for those
## (hosted()). Outside a browser there is no page and all of this does nothing.

const JS := "webspacePage"

## What origin() answers once known; tests set it to stand in for a page.
static var page_origin := ""

static var _callbacks: Array[JavaScriptObject] = []  # the page only borrows them


## The page's server ("https://host[:port]"), "" outside a browser.
static func origin() -> String:
	if page_origin == "" and OS.has_feature("web"):
		page_origin = str(JavaScriptBridge.get_interface("location").origin)
	return page_origin


## The app runs in a browser's page.
static func hosted() -> bool:
	return origin() != ""


static func _page() -> JavaScriptObject:
	return JavaScriptBridge.get_interface(JS) if OS.has_feature("web") else null


## `moved` runs with the space's address and how far (-1 is Back) when the
## browser goes to another entry; `back` when its Back should close what is open
## over the space (cover()).
static func listen(moved: Callable, back: Callable) -> void:
	var page := _page()
	if page:
		page.listen(_callback(func(a: Array) -> void: moved.call(str(a[0]), int(a[1]))),
			_callback(func(_a: Array) -> void: back.call()))


## `address` is the space on screen: the tab's address and title follow it.
static func show(address: String, title: String) -> void:
	var page := _page()
	if page:
		page.show(address, title)


## Something is open over the space, or no longer.
static func cover(on: bool) -> void:
	var page := _page()
	if page:
		page.cover(on)


## Takes the tab to another page: another server's space, or this server's list
## of spaces.
static func leave(address: String) -> void:
	var page := _page()
	if page:
		page.leave(address)


## This server's list of spaces.
static func leave_to_front() -> void:
	leave(origin() + "/")


## Loads the page again, with the app the server has now.
static func reload() -> void:
	var page := _page()
	if page:
		page.reload()


## The device's share sheet; false where the browser has none.
static func share(address: String, title: String) -> bool:
	var page := _page()
	return page != null and bool(page.share(address, title))


## Whether the page can fill the screen (not on an iPhone).
static func can_fill_screen() -> bool:
	var page := _page()
	return page != null and bool(page.canFillScreen())


## Opens the installed app on this device with a webspace:// link.
static func open_app(link: String) -> void:
	var page := _page()
	if page:
		page.openApp(link)


## Lets the person pick a file, as FilePicker.pick() answers.
static func pick_file(extensions: PackedStringArray, max_bytes: int) -> Dictionary:
	var out := {ok = false, cancelled = true, name = "", path = "", bytes = PackedByteArray(), too_large = false, error = ""}
	var page := _page()
	if page == null:
		return out
	var picked := Picked.new()
	var kept := JavaScriptBridge.create_callback(func(a: Array) -> void: picked.done.emit(a))
	page.pick(",".join(Array(extensions).map(func(e: String) -> String: return "." + e)), max_bytes, kept)
	var a: Array = await picked.done
	if a.is_empty():
		return out
	out.cancelled = false
	out.name = str(a[0])
	out.path = out.name
	out.too_large = int(a[1]) > max_bytes
	if a.size() > 2:
		out.bytes = JavaScriptBridge.js_buffer_to_packed_byte_array(a[2])
		out.ok = true
	return out


## Hands the person a file: the browser keeps it with its downloads.
static func save_file(file_name: String, bytes: PackedByteArray) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.download_buffer(bytes, file_name)


static func _callback(f: Callable) -> JavaScriptObject:
	var c := JavaScriptBridge.create_callback(f)
	_callbacks.append(c)
	return c


class Picked:
	extends RefCounted
	signal done(what: Array)
