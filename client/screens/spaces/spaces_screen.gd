class_name SpacesScreen
extends Screen
## All of a server's spaces, from the start page's See all or the site panel
## inside a space: a side panel (a bottom sheet on portrait phones) with how
## many people are on the server now and a card per space, the open one marked
## "You're here". Opening a card leaves for that space
## (SpacesModel.open_requested).
##
## Args: origin (the server, any address on it works), here (the open
## space's path).

## The panel's width on larger screens, dp, and its card columns.
const SIDE_DP := 420.0
const COLUMNS := 2

var sheet: Sheet
var summary: Label
var grid: GridContainer
var empty: EmptyState
var api: ServerSpaces
var _from_sheet := false


func make_model() -> ScreenModel:
	return SpacesModel.new()


func build() -> void:
	api = B.named(ServerSpaces.new(), "Api") as ServerSpaces
	add_child(api)
	model.api = api
	sheet = B.named(Sheet.new(), "Spaces")
	sheet.sheet_fraction = 0.85
	sheet.closed.connect(func() -> void:
		_from_sheet = true
		close()
		_from_sheet = false)
	sheet.visibility_changed.connect(func() -> void:
		if not sheet.visible and not is_open():
			hide())
	add_child(sheet)
	summary = B.named(Text.line("", &"caption"), "Summary") as Label
	B.data(summary)
	grid = B.grid(COLUMNS)
	empty = EmptyState.make(&"layout-grid", "No spaces to show")
	empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	B.add(sheet.add_scroll_body([summary]), [grid, empty])
	sheet.fit_to = null  # the full height, whatever the server lists
	Bind.on(self, model.changed, refresh)


func enter(args: Dictionary) -> void:
	model.load_from(String(args.get("origin", "")), String(args.get("here", "")))
	refresh()


func present() -> void:
	show()
	sheet.edge = Sheet.Edge.AUTO
	sheet.side_width = SIDE_DP
	sheet.open()


func conceal() -> void:
	if not _from_sheet:
		sheet.close()


## Rebuilds the cards (a server lists at most ServerSpaces.MAX_SPACES).
func refresh() -> void:
	if not _built:
		return
	sheet.title = model.title()
	B.data(sheet.title_label)  # translated here, with the host (data) in it
	summary.text = model.summary()
	summary.visible = summary.text != ""
	for c in grid.get_children():
		grid.remove_child(c)
		c.queue_free()
	var compact := Ui.is_compact(get_viewport())
	for row: Dictionary in model.rows():
		grid.add_child(SpaceCard.make(model, row, compact))
	empty.visible = not model.has_any()
	grid.visible = model.has_any()
	if model.state == SpacesModel.State.LOADING:
		empty.set_content(&"loader-circle", "Asking the server…")
	elif model.state == SpacesModel.State.FAILED:
		empty.set_content(&"wifi-off", "The server didn't answer", "Its spaces show here once it does.")
	else:
		empty.set_content(&"layout-grid", "No spaces to show", "This server lists none.")
