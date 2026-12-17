class_name PageStack
extends Control
## Full-screen pages pushed over whatever is open (UI kit 2, K3): a header
## with Back and a title, and the page's content (scrolling by default).
## Back, Esc and gamepad B pop the top page through UiStack, so pages need
## no key handling of their own. Settings sub-pages (Licences), About and
## the kit gallery use it.
##
##     var page := PageStack.shared().push("Licences", list)
##     PageStack.shared().pop()
##
## shared() lives in UiStack's PAGE host, above settings and sheets; a
## screen can also own a PageStack of its own.

signal page_pushed(title: String)
signal page_popped(title: String)

## Widest a page's content gets on big screens (dp).
const MAX_BODY_WIDTH := 760.0

static var _shared: PageStack

## Open pages, bottom to top (each a Control with meta "title").
var pages: Array[Control] = []


## The app-wide stack in UiStack's PAGE host.
static func shared() -> PageStack:
	if _shared and is_instance_valid(_shared) and _shared.is_inside_tree():
		return _shared
	_shared = PageStack.new()
	_shared.name = "Pages"
	UiStack.host(UiStack.Layer.PAGE).add_child(_shared)
	return _shared


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	UiStack.track(self, UiStack.Layer.PAGE)


func is_open() -> bool:
	return not pages.is_empty()


## Back pops one page.
func close() -> void:
	pop()


func depth() -> int:
	return pages.size()


func top() -> Control:
	return pages.back() if not pages.is_empty() else null


## Pushes a page titled `title` showing `content`. With `scroll` the content
## scrolls vertically inside a column at most MAX_BODY_WIDTH wide; without
## it, the content fills the page (it scrolls by itself, like a gallery).
func push(title: String, content: Control, scroll := true) -> Control:
	var page := Control.new()
	page.name = "Page%d" % pages.size()
	page.set_meta(&"title", title)
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.mouse_filter = Control.MOUSE_FILTER_STOP
	page.accessibility_name = title
	var bg := Panel.new()
	bg.theme_type_variation = &"Page"
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.add_child(bg)
	var margin := MarginContainer.new()
	margin.theme_type_variation = &"Pad16"
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.add_child(margin)
	var col := VBoxContainer.new()
	margin.add_child(col)
	var head := HBoxContainer.new()
	head.name = "Head"
	head.theme_type_variation = &"SnugHBox"
	col.add_child(head)
	var back := IconButton.make(&"chevron-left", B.shortcut_tip("Back", "Esc"), pop)
	back.name = "Back"
	head.add_child(back)
	var heading := Text.heading(title)
	heading.name = "Title"
	heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(heading)
	if scroll:
		var sc := ScrollContainer.new()
		sc.follow_focus = true
		sc.name = "Scroll"
		sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
		col.add_child(sc)
		var center := HBoxContainer.new()
		center.alignment = BoxContainer.ALIGNMENT_CENTER
		center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sc.add_child(center)
		content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		center.add_child(content)
		var limit := func() -> void:
			content.custom_minimum_size.x = minf(Ui.dp(MAX_BODY_WIDTH), maxf(sc.size.x, 0.0))
			content.size_flags_horizontal = Control.SIZE_SHRINK_CENTER if sc.size.x > Ui.dp(MAX_BODY_WIDTH) else Control.SIZE_EXPAND_FILL
		sc.resized.connect(limit)
	else:
		content.size_flags_vertical = Control.SIZE_EXPAND_FILL
		col.add_child(content)
	add_child(page)
	pages.append(page)
	UiStack.raise(self)
	Motion.show(page, Motion.Kind.SLIDE_UP)
	UiStack.focus_first(page)
	page_pushed.emit(title)
	return page


## Pops the top page. Nothing to pop is fine.
func pop() -> void:
	if pages.is_empty():
		return
	var page: Control = pages.pop_back()
	var title := str(page.get_meta(&"title", ""))
	var t := Motion.hide(page, Motion.Kind.SLIDE_UP, Motion.FAST)
	if t:
		t.finished.connect(page.queue_free)
	else:
		page.queue_free()
	page_popped.emit(title)
	UiStack.changed.emit()
	if not pages.is_empty():
		UiStack.focus_first(pages.back())


## Pops every page.
func clear() -> void:
	while not pages.is_empty():
		pop()
