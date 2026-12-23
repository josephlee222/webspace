class_name NewSpaceScreen
extends Screen
## New space (docs/creating.md, mockup "New space"): finished games and places
## as picture tiles, blank ground as chips and the person's own templates,
## filtered by tabs. The picked one's details (NewSpaceDetails) and Create stay
## beside them in a wide window; on a phone they open in a sheet.

const DETAILS_DP := 360.0
## From this width the details sit beside the templates.
const BESIDE_DP := 880.0
## The tabs' width between the title and Close.
const TABS_DP := 400.0
const MAX_COLUMNS := 4
const TITLES := {&"game": "Games to play", &"place": "Places to be", &"blank": "Blank ground", &"mine": "My templates"}
const TABS := {&"": "All", &"game": "Games", &"place": "Places", &"blank": "Blank", &"mine": "Mine"}

var header: SheetHeader
var tabs: SegmentedControl
var sections: VBoxContainer
var details: NewSpaceDetails
var create: Button
var beside: Inset
var sheet: Sheet
var _head: VBoxContainer
var _body: ScrollContainer
var _pad: Inset
var _beside_box: VBoxContainer
var _beside_scroll: ScrollContainer
var _tab_kinds: Array[StringName] = []
var _listed: Array = []  # the templates the sections hold now
var _wide := false


func make_model() -> ScreenModel:
	return NewSpaceModel.new()


func build() -> void:
	show_kind = Motion.Kind.SLIDE_UP
	hide_kind = Motion.Kind.SLIDE_UP
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := B.named(Panel.new(), "Page") as Panel
	B.look(bg, &"Page")
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	Ui.bleed(bg)
	header = SheetHeader.make(tr("New space"))
	header.closed.connect(close)
	_head = B.vbox(&"md", [header])
	sections = B.named(B.vbox(&"2xl"), "Sections") as VBoxContainer
	_body = B.scroll(sections)
	_pad = B.inset(B.vbox(&"lg", [_head, B.expand(_body, true)]), [&"lg", &"none"])
	details = NewSpaceDetails.new()
	details.create_pressed.connect(func(title: String) -> void: (model as NewSpaceModel).create(title))
	details.remove_pressed.connect(_ask_remove)
	create = B.named(B.button(tr("Create and open the editor"), &"filled",
		func() -> void: (model as NewSpaceModel).create(details.title_field.text), &"accent"), "Create") as Button
	create.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_beside_scroll = B.scroll()
	_beside_box = B.vbox(&"lg", [B.expand(_beside_scroll, true)])
	beside = B.named(B.inset(B.card(B.inset(_beside_box, &"lg")), [&"lg", &"lg", &"lg", &"none"]), "Beside") as Inset
	B.width(beside, DETAILS_DP)
	var row := B.named(B.hbox(&"none", [B.expand(_pad, true), beside]), "Row") as HBoxContainer
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(row)
	sheet = Sheet.new()
	sheet.name = "DetailsSheet"
	B.data(sheet.title_label)  # translated already, or the person's own name
	sheet.use_scrim = true
	sheet.sheet_fraction = 0.9
	sheet.add_scroll_body()
	sheet.closed.connect(_on_sheet_closed)
	add_child(sheet)
	Bind.on(self, model.changed, _render)
	Bind.layout(self, _layout)


func enter(_args: Dictionary) -> void:
	_layout()
	_body.scroll_vertical = 0
	(model as NewSpaceModel).start(_wide)


func leave() -> void:
	if sheet.is_open():
		sheet.close()


func _render() -> void:
	var m: NewSpaceModel = model
	_fill_tabs(m)
	_fill_sections(m)
	details.show_template(m.template(), m.picture(m.template()) if m.picked != "" else null)
	sheet.title = details.name_label.text
	beside.visible = _wide
	create.disabled = m.picked == "" or m.creating()
	create.text = tr("Making your space…") if m.creating() else tr("Create and open the editor")
	if m.picked == "" and sheet.is_open():
		sheet.close()


func _fill_tabs(m: NewSpaceModel) -> void:
	var kinds: Array[StringName] = [NewSpaceModel.ALL]
	kinds.append_array(m.kinds())
	if kinds != _tab_kinds:
		_tab_kinds = kinds
		if tabs:
			tabs.queue_free()
		tabs = B.named(SegmentedControl.make(kinds.map(func(k: StringName) -> String: return tr(TABS[k]))), "Tabs") as SegmentedControl
		tabs.selected.connect(func(i: int) -> void: m.set_kind(_tab_kinds[i]))
		_place_head()
	tabs.index = maxi(_tab_kinds.find(m.kind), 0)


## Tiles stay while the list is the same: only the ring moves, so focus and
## the scroll do too.
func _fill_sections(m: NewSpaceModel) -> void:
	var shown: Array = m.kinds().filter(func(k: StringName) -> bool: return m.kind == NewSpaceModel.ALL or m.kind == k)
	var key := shown.map(func(k: StringName) -> Array: return [k, m.of_kind(k).map(func(t: Dictionary) -> String: return t.name)])
	if _listed != key:
		_listed = key
		for c in sections.get_children():
			sections.remove_child(c)
			c.queue_free()
		for k: StringName in shown:
			var items: Control = _chips(m.of_kind(k)) if k == &"blank" else _tiles(m, m.of_kind(k))
			sections.add_child(B.named(B.vbox(&"md", [SectionHeader.make(tr(TITLES[k])), items]), String(k).capitalize()))
		sections.add_child(B.gap(&"lg"))
	for g: Node in sections.find_children("Items", "", true, false):
		if g is TileGrid:
			(g as TileGrid).selected_id = StringName(m.picked)
		else:
			for b: Button in g.get_children():
				var on := b.name == m.picked
				b.set_pressed_no_signal(on)
				B.look_of(b, &"tonal" if on else &"outline", &"accent" if on else &"neutral")


func _tiles(m: NewSpaceModel, list: Array[Dictionary]) -> TileGrid:
	var grid := B.named(TileGrid.new(), "Items") as TileGrid
	grid.max_columns = MAX_COLUMNS
	for t in list:
		var saved: bool = t.kind == "mine"
		var tile := Tile.card(StringName(t.name), t.title if saved else tr(String(t.title)),
			tr("Saved %s") % NewSpaceModel.when(t) if saved else tr(String(t.line)), m.picture(t))
		tile.name = String(t.name)
		if saved:
			B.data(tile.name_label)
			B.data(tile.line_label)
		grid.add_tile(tile)
	grid.chosen.connect(_pick)
	return grid


func _chips(list: Array[Dictionary]) -> HFlowContainer:
	var flow := B.named(B.flow(&"sm"), "Items") as HFlowContainer
	for t in list:
		var b := B.button(tr(String(t.title)), &"outline", _pick.bind(StringName(t.name)), &"neutral", tr(String(t.line)))
		b.toggle_mode = true  # the picked one is pressed: its state reaches screen readers
		b.name = String(t.name)
		flow.add_child(b)
	return flow


func _pick(name_: StringName) -> void:
	(model as NewSpaceModel).pick(String(name_))
	if not _wide and not sheet.is_open():
		sheet.open()


## Closing the sheet drops the pick: nothing on the page says it is there.
func _on_sheet_closed() -> void:
	if not _wide:
		(model as NewSpaceModel).pick("")


func _layout() -> void:
	var was := _wide
	_wide = not Ui.is_compact(get_viewport()) and size.x >= Ui.dp(BESIDE_DP)
	_pad.set_sides([&"3xl", &"xl"] if _wide else [&"lg", &"md"])
	if _wide and sheet.is_open():
		sheet.close()
	_move_details()
	_place_head()
	if _wide and not was and is_open() and (model as NewSpaceModel).picked == "":
		(model as NewSpaceModel).start(true)
	elif _wide != was:
		_render()


## The details and Create: beside the templates, or in the sheet.
func _move_details() -> void:
	_move(details, _beside_scroll if _wide else sheet.fit_to)
	details.name_label.visible = _wide  # the sheet's header says it
	_move(create, _beside_box if _wide else sheet.footer)
	B.expand(details)


static func _move(part: Control, to: Control) -> void:
	if part.get_parent() == to:
		return
	if part.get_parent():
		part.get_parent().remove_child(part)
	to.add_child(part)


## Tabs between the title and Close in a wide window, under them on a phone.
func _place_head() -> void:
	if tabs == null:
		return
	B.width(tabs, TABS_DP if _wide else 0.0)
	_move(tabs, header.actions if _wide else _head)


func _ask_remove(name_: String, title: String) -> void:
	var d := Dialog.confirm(tr("Delete %s?") % title, tr("Spaces you made from it stay."), tr("Delete"), &"danger")
	d.chosen.connect(func(what: StringName, _t: String) -> void:
		if what != Dialog.CANCEL:
			(model as NewSpaceModel).remove(name_))
	d.open()
