class_name DebugScreen
extends Screen
## The full debug panel (plan M6.17; a Screen since S5): a side sheet with
## Performance, Network, Space, Logic (v0.2 M10.15), Tools and Log tabs and
## Copy report.
## DebugModel has the numbers and runs the tools; DebugMenu opens this
## route (F3, a three-finger tap) and feeds the model.

## Panel width, dp (at most WIDTH_SHARE of a narrow window); its margin.
const WIDTH_DP := 460.0
const WIDTH_SHARE := 0.9
const MARGIN_DP := 8.0
## Text inside the panel: its width less the panel's padding, dp.
const TEXT_INSET_DP := 64.0
const GRAPH_DP := 96.0
## Logic tab column widths, dp.
const KIND_DP := 96.0
const NAME_DP := 120.0
const TIME_DP := 72.0
## The tools' switches and buttons: [id, label, sub-line].
const SWITCHES := [
	["collisions", "Collision shapes", "Reloads the space"],
	["wireframe", "Wireframe", "The first time reloads the space"],
	["markers", "Portal and spawn markers", ""],
]
const BUTTONS := [["respawn", "Respawn"], ["reload", "Reload space"], ["clear_cache", "Clear downloads"],
	["restore", "Turn all off"]]

var panel: PanelContainer
var tab_bar: TabRow
var pages := {}  # tab title -> Control
var texts := {}  # tab title -> Label
var perf_graph: FrameGraph
var log_label: Label
var tool_rows := {}  # "collisions"... -> row or button
## The Logic tab: where the values come from, the admin token, the tables.
var logic_source: Label
var token_field: TextField
var logic_table: DataTable
var events_table: DataTable


func make_model() -> ScreenModel:
	return DebugModel.new()


func build() -> void:
	var m := model as DebugModel
	var copy := B.named(B.button("Copy report", &"FlatButton", m.copy_report), "Copy")
	var head := B.hbox(&"", [B.expand(Text.title("Debug")), copy, IconButton.make(&"x", "Close (F3)", close)])
	tab_bar = B.named(TabRow.make(DebugModel.TABS, DebugModel.TABS.find(m.current_tab)), "Tabs")  # scrolls when narrow
	tab_bar.tab_changed.connect(func(i: int) -> void: _show_tab(DebugModel.TABS[i]))
	var stack := B.vbox()
	for t: String in DebugModel.TABS:
		var page := B.named(B.expand(B.vbox()), t) as VBoxContainer
		page.visible = t == m.current_tab
		stack.add_child(page)
		pages[t] = page
	perf_graph = FrameGraph.new()
	perf_graph.custom_minimum_size.y = Ui.dp(GRAPH_DP)
	pages["Performance"].add_child(perf_graph)
	for t: String in ["Performance", "Network", "Space", "Log"]:
		var l := Text.wrapped("", &"CaptionLabel")
		pages[t].add_child(l)
		texts[t] = l
	log_label = B.named(texts["Log"], "LogText")
	log_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY  # long paths break anywhere
	_build_tools(pages["Tools"])
	_build_logic(pages["Logic"])
	panel = B.named(B.card(B.vbox(&"", [head, tab_bar, B.scroll(stack)]), &"Sheet"), "Panel")
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_bottom = 1.0
	add_child(panel)
	resized.connect(_fit)
	Bind.on(self, Ui.scale_changed, func(_s: float) -> void: _fit())
	_fit()
	Bind.changed(self, m, _render)
	m.note.connect(func(text: String) -> void: Toast.say(self, text))


func enter(_args: Dictionary) -> void:
	_show_tab((model as DebugModel).current_tab)


func _build_tools(page: VBoxContainer) -> void:
	var m := model as DebugModel
	for spec: Array in SWITCHES:
		var row := B.named(ToggleRow.new(spec[1], false, spec[2]), spec[0]) as ToggleRow
		row.toggled.connect(func(on: bool) -> void: m.set_tool(spec[0], on))
		page.add_child(row)
		tool_rows[spec[0]] = row
	var lat := B.named(SliderRow.new("Simulated latency", 0.0, DebugTools.MAX_LATENCY_MS, 50.0, 0.0), "latency") as SliderRow
	lat.format = func(v: float) -> String: return "+%d ms" % roundi(v)
	lat.value_label.text = lat.format.call(0.0)
	lat.value_changed.connect(func(v: float) -> void: m.set_latency(roundi(v)))
	page.add_child(lat)
	tool_rows["latency"] = lat
	var buttons := B.flow()
	for spec: Array in BUTTONS:
		var b := B.named(B.button(spec[1], &"ChipButton", m.run_tool.bind(spec[0])), spec[0]) as Button
		buttons.add_child(b)
		tool_rows[spec[0]] = b
	page.add_child(buttons)


func _build_logic(page: VBoxContainer) -> void:
	var m := model as DebugModel
	logic_source = B.named(Text.wrapped("", &"CaptionLabel"), "LogicSource")
	token_field = B.named(TextField.new(), "AdminToken")
	token_field.placeholder = "Admin token (kept until you quit)"
	token_field.secret = true
	token_field.submitted.connect(m.set_admin_token)
	logic_table = B.named(DataTable.make([
		{title = "Kind", width_dp = KIND_DP}, {title = "Name", width_dp = NAME_DP}, {title = "Value", mono = true, expand = true},
	]), "LogicState")
	logic_table.empty_text = "No values yet"
	events_table = B.named(DataTable.make([{title = "Time", width_dp = TIME_DP, mono = true}, {title = "Event", expand = true}]),
		"LogicEvents")
	events_table.empty_text = "No events yet"
	B.add(page, [logic_source, token_field, Text.heading("Values"), logic_table, Text.heading("Last events"), events_table])


func _show_tab(title: String) -> void:
	var was := tab_bar.current
	var now := DebugModel.TABS.find(title)
	tab_bar.set_block_signals(true)
	tab_bar.current = now
	tab_bar.set_block_signals(false)
	var old: Control = pages.get(DebugModel.TABS[was]) if was >= 0 and was != now and is_open() else null
	for t: String in DebugModel.TABS:
		(pages[t] as Control).visible = t == title
	if old:  # content moves the way the tabs did
		Motion.crossfade(old, pages[title], Motion.FAST, Vector2(Motion.TAB_SHIFT_DP * signf(now - was), 0.0))
	(model as DebugModel).show_tab(title)


func _render() -> void:
	var m := model as DebugModel
	for t: String in texts:
		if m.texts.has(t) and (texts[t] as Label).text != m.texts[t]:
			(texts[t] as Label).text = m.texts[t]
	if m.current_tab == "Performance":
		perf_graph.set_samples(m.perf_samples)
	if m.current_tab == "Tools" and m.tools:
		_sync_tools(m.tools)
	if m.current_tab == "Logic":
		logic_source.text = m.logic_source
		logic_table.set_rows(m.logic_rows)
		events_table.set_rows(m.logic_events)
		events_table.highlight(events_table.rows.size() - 1)


## Switches follow the tools (they change from outside too: Turn all off).
func _sync_tools(tools: DebugTools) -> void:
	(tool_rows["collisions"] as ToggleRow).check.set_pressed_no_signal(tools.collisions)
	(tool_rows["wireframe"] as ToggleRow).check.set_pressed_no_signal(tools.wireframe)
	(tool_rows["markers"] as ToggleRow).check.set_pressed_no_signal(tools.markers)
	var lat := tool_rows["latency"] as SliderRow
	if roundi(lat.value) != tools.latency_ms:
		lat.slider.set_value_no_signal(tools.latency_ms)
		lat.value_label.text = lat.format.call(float(tools.latency_ms))


## On the right, at most WIDTH_SHARE of a narrow window.
func _fit() -> void:
	var m := Ui.dp(MARGIN_DP)
	var want := minf(Ui.dp(WIDTH_DP), size.x * WIDTH_SHARE) if size.x > 0.0 else Ui.dp(WIDTH_DP)
	panel.offset_left = -want - m
	panel.offset_right = -m
	panel.offset_top = m
	panel.offset_bottom = -m
	for l: Label in texts.values():
		l.custom_minimum_size.x = maxf(want - Ui.dp(TEXT_INSET_DP), 0.0)
