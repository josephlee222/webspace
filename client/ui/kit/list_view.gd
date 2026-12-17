class_name ListView
extends ScrollContainer
## A long list that builds only what is needed (UI structure plan, S1).
## set_items() keeps the row of every item whose key and data are unchanged
## (deleting one history entry rebuilds nothing else), and builds rows a
## page at a time: the first PAGE at once, the next when the list is
## scrolled or focused near its end. History with 500 visits opens as fast
## as with 40.
##
##     list.row_builder = func(item: Dictionary) -> Control: return ListRow.make(item.title)
##     list.key = &"address"
##     list.set_items(model.items)
##
## `section_of` (item -> String) groups the rows under caption headers
## ("Today", "Yesterday"): a header goes in wherever the section changes,
## so items must come sorted by section (v0.2 M7-A).

## Rows built per page.
const PAGE := 40
## Build the next page when the end is this many screen heights away.
const AHEAD := 1.0

## (item: Dictionary) -> Control
var row_builder: Callable
## The item field that identifies it (rows are kept per key).
var key := &"id"
## (item: Dictionary) -> String; empty for no headers.
var section_of: Callable
var rows: VBoxContainer

var _items: Array = []
var _built := {}  # key -> {item, row}
var _count := 0  # rows built, from the top
var _headers := {}  # section title -> header Label


func _init() -> void:
	follow_focus = true
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	rows = VBoxContainer.new()
	rows.name = "Rows"
	rows.theme_type_variation = &"TightVBox"
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(rows)
	get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _maybe_grow())
	rows.resized.connect(_maybe_grow)


func set_items(items: Array) -> void:
	_items = items
	var want := mini(maxi(_count, PAGE), items.size())
	_build(want)


func items() -> Array:
	return _items


func item_count() -> int:
	return _items.size()


## Rows built so far.
func built_count() -> int:
	return _count


## The row for `item_key`, or null if not built yet.
func row_for(item_key: Variant) -> Control:
	var b: Dictionary = _built.get(item_key, {})
	return b.get("row")


## Builds the next page now (tests; scrolling does it by itself).
func grow() -> void:
	if _count < _items.size():
		_build(mini(_count + PAGE, _items.size()))


## The section header for `title` (tests, or to style it).
func header_for(title: String) -> Label:
	return _headers.get(title)


func _build(n: int) -> void:
	var keep := {}
	var keep_headers := {}
	var at := 0  # child position: rows and headers
	var section := ""
	for i in n:
		var item: Dictionary = _items[i]
		if section_of.is_valid():
			var s: String = section_of.call(item)
			if s != section or i == 0:
				section = s
				if s != "":
					_place(_header(s), at)
					keep_headers[s] = _headers[s]
					at += 1
		var k: Variant = item.get(key)
		var old: Dictionary = _built.get(k, {})
		var row: Control = old.get("row")
		if row == null or old.item != item:
			row = row_builder.call(item)
			row.focus_entered.connect(_on_row_focus.bind(row))
		row.set_meta(&"list_index", i)
		keep[k] = {item = item, row = row}
		_place(row, at)
		at += 1
	for k: Variant in _built:
		if not keep.has(k) or keep[k].row != _built[k].row:
			var gone: Control = _built[k].row
			rows.remove_child(gone)
			gone.queue_free()
	for s: String in _headers:
		if not keep_headers.has(s):
			var gone: Control = _headers[s]
			rows.remove_child(gone)
			gone.queue_free()
	_built = keep
	_headers = keep_headers
	_count = n


func _place(c: Control, at: int) -> void:
	if c.get_parent() != rows:
		rows.add_child(c)
	rows.move_child(c, at)


func _header(title: String) -> Label:
	var h: Label = _headers.get(title)
	if h == null:
		h = B.data(Text.caption(title)) as Label
		h.name = "Section"
		h.custom_minimum_size.y = Ui.dp(UiTokens.MIN_TOUCH - UiTokens.SPACE_LG)
		h.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		_headers[title] = h
	return h


func _maybe_grow() -> void:
	if _count >= _items.size() or not is_inside_tree():
		return
	var bar := get_v_scroll_bar()
	if bar.max_value - (bar.value + size.y) <= size.y * AHEAD:
		grow.call_deferred()


func _on_row_focus(row: Control) -> void:
	if int(row.get_meta(&"list_index", 0)) >= _count - 2:
		grow.call_deferred()
