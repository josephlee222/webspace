class_name ContentColumn
extends Container
## Centres its children in a column no wider than a named width (v0.3
## M13.2), with gutters that follow the size class, so every page of a kind
## lines up: the start page and lists in `page` (960 dp), settings and
## forms in `form` (680 dp), short dialogs and empty states in `narrow`
## (480 dp; UiTokens.COLUMNS, UiTokens.GUTTERS).
##
##     B.column(list, &"form")
##
## Children fill the column's height; put it inside a scroll, or a scroll
## inside it.

## A UiTokens.COLUMNS name.
var width_name := &"page":
	set(v):
		if not UiTokens.COLUMNS.has(v):
			push_error("ContentColumn: no width %s (UiTokens.COLUMNS)" % v)
		width_name = v
		queue_sort()
		update_minimum_size()


static func of(child: Control, width := &"page") -> ContentColumn:
	var c := ContentColumn.new()
	c.width_name = width
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if child:
		c.add_child(child)
	return c


func _ready() -> void:
	Ui.scale_changed.connect(_on_scale_changed)


func _on_scale_changed(_s: float) -> void:
	queue_sort()
	update_minimum_size()


## The gutter on each side for the window's size class, in pixels.
func gutter() -> float:
	return Ui.dp(UiTokens.GUTTERS[Ui.size_class(get_viewport()) if is_inside_tree() else 0])


## The column's width at the current size, in pixels.
func column_width() -> float:
	var cap := Ui.dp(UiTokens.COLUMNS.get(width_name, UiTokens.COLUMNS[&"page"]))
	return maxf(minf(size.x - 2.0 * gutter(), cap), 0.0)


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN:
		var w := column_width()
		var rect := Rect2((size.x - w) / 2.0, 0.0, w, size.y)
		for c in get_children():
			if c is Control and c.visible and not c.top_level:
				fit_child_in_rect(c, rect)


func _get_minimum_size() -> Vector2:
	var m := Vector2.ZERO
	for c in get_children():
		if c is Control and c.visible and not c.top_level:
			m = m.max(c.get_combined_minimum_size())
	return m
