class_name WebPage
extends RefCounted
## The page around the app in a browser (wsd's /_play, server/internal/webapp).
## It belongs to one server: spaces there open in the app, and one on another
## server is a new page. Outside a browser there is no page and all of this
## does nothing.

const JS := "webspacePage"

## What origin() answers once known; tests set it to stand in for a page.
static var page_origin := ""


## The page's server ("https://host[:port]"), "" outside a browser.
static func origin() -> String:
	if page_origin == "" and OS.has_feature("web"):
		page_origin = str(JavaScriptBridge.get_interface("location").origin)
	return page_origin


## `address` is the space on screen: the tab's address and title follow it.
static func show(address: String, title: String) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.get_interface(JS).show(address, title)


## Takes the tab to another server's page.
static func leave(address: String) -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.get_interface(JS).leave(address)


## Loads the page again, with the app the server has now.
static func reload() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.get_interface(JS).reload()
