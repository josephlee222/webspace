class_name ServerSpacesRow
extends VBoxContainer
## The start page's "Spaces on <host>" row (v0.4.0 R.29, mockup board 8):
## the spaces of the server last visited, with how many people are in each
## now, one row of cards and See all for the rest. It hides when there is
## no such server or it lists nothing (kept lists show offline).

## func(address): opens a space. func(origin): opens the Spaces page.
var on_open: Callable
var on_see_all: Callable
var model := SpacesModel.new()
var title: Label
var summary: Label
var see_all: Button
var grid: GridContainer
var _compact := false


func _init(open: Callable, open_all: Callable) -> void:
	on_open = open
	on_see_all = open_all
	name = "ServerSpaces"
	theme_type_variation = &"CozyVBox"
	visible = false
	var api := B.named(ServerSpaces.new(), "Api") as ServerSpaces
	add_child(api)
	model.api = api
	title = B.data(Text.heading("")) as Label
	summary = B.data(Text.line("", &"CaptionLabel")) as Label
	summary.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS  # on a narrow page it gives way first
	summary.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	see_all = B.named(B.button("See all", &"TextButton", func() -> void: on_see_all.call(model.origin)), "SeeAll")
	see_all.focus_mode = Control.FOCUS_ALL
	add_child(B.hbox(&"", [title, B.expand(summary), see_all]))
	grid = B.grid(5)
	add_child(grid)
	model.changed.connect(_render)
	model.open_requested.connect(func(address: String) -> void: on_open.call(address))


## Lists `origin`'s spaces in one row of `columns` cards.
func show_for(origin: String, columns: int, compact: bool) -> void:
	grid.columns = maxi(columns, 1)
	_compact = compact
	model.load_from(origin)


func _render() -> void:
	var rows := model.rows()
	visible = model.origin != "" and not rows.is_empty()
	title.text = model.title()
	summary.text = model.summary()
	for c in grid.get_children():
		grid.remove_child(c)
		c.queue_free()
	for i in mini(rows.size(), grid.columns):
		grid.add_child(SpaceCard.make(model, rows[i], _compact))
