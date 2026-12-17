class_name DebugPanel
extends CanvasLayer
## The debug menu (plan M6.17), replacing the M1.8 frame-time overlay.
## F3 (toggle_debug_overlay) or a three-finger tap cycles hidden, a small
## card (frame rate, frame-time graph, CPU/GPU, draws, memory, heat, round
## trip) and the full panel with Performance, Network, Space, Tools and Log
## tabs. Release builds show only the card (Settings > Display > Show frame
## rate) unless Settings > About > Developer tools is on.
##
## Cost: frame times go into a ring every frame (one store); text, graphs and
## numbers refresh REFRESH_HZ times a second and only for what is shown.
## Hidden, it does no work at all.

signal mode_changed(mode: Mode)

enum Mode { HIDDEN, COMPACT, FULL }

const TABS := ["Performance", "Network", "Space", "Tools", "Log"]
const REFRESH_HZ := 4.0
## Seconds of frame times in the Performance graph and the 1% low.
const HISTORY_SEC := 10.0
const PANEL_WIDTH := 460.0

## A three-finger tap must lift within this time to count.
@export var tap_max_sec := 0.35

var mode := Mode.HIDDEN
## What closing the full panel goes back to (COMPACT with Show frame rate).
var rest_mode := Mode.HIDDEN
## The full panel and its tools; release builds need Settings > About >
## Developer tools.
var dev_tools := not OS.has_feature("template"):
	set(v):
		dev_tools = v
		if not v and mode == Mode.FULL:
			set_mode(Mode.COMPACT)
		if not v and tools:
			tools.restore()

## Shown when set (duck-typed so tests can hand in stubs).
var quality: QualityManager
var chunks: ChunkStreamer
var runtime: Object  # SpaceRuntime
var presence: Object  # PresenceSync
var tools: DebugTools
## Process start to the first frame, ms (0 = not known yet).
var startup_ms := 0

var frames := SampleRing.new(1200)
var rtts := SampleRing.new(120)  # 30 s at 4 Hz

var card: PanelContainer
var card_label: Label
var card_graph: FrameGraph
var panel: PanelContainer
var tab_bar: TabBar
var pages := {}  # tab title -> Control
var texts := {}  # tab title -> Label
var perf_graph: FrameGraph
var log_label: Label
var tool_rows := {}  # "collisions"... -> row
var current_tab := "Performance"

var _since := 0.0
var _new_frames := 0
var _measuring := false
var _rates := {}  # bandwidth and snapshot rates since the last refresh
var _last_stats := {}
var _last_stats_usec := 0
var _log_version := -1
var _thermal := Thermal.State.UNKNOWN
var _slow_tick := 0  # refreshes since the last slow read (heat, disk)
var _cache_bytes := 0
var _fingers := {}  # index -> press time (msec)
var _tap_start_msec := 0
var _tap_peak := 0


func _init() -> void:
	name = "Debug"
	layer = 100
	UiStack.track(self, UiStack.Layer.SHEET)


func _ready() -> void:
	InputActions.ensure_registered()
	var safe := SafeArea.new()  # clear of notches and rounded corners
	safe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(safe)
	_build_card(safe)
	_build_panel(safe)
	tools = DebugTools.new()
	add_child(tools)
	visible = false
	set_process(false)


func _exit_tree() -> void:
	_measure(false)


## Hands in what the tabs read and the tools change.
func attach(rt: Object, pr: Object, respawner: Object) -> void:
	runtime = rt
	presence = pr
	tools.attach(rt, pr, respawner)


func set_mode(m: Mode) -> void:
	if m == Mode.FULL and not dev_tools:
		m = Mode.COMPACT
	var changed := m != mode
	mode = m
	if changed and m == Mode.FULL:
		UiStack.raise(self)
	visible = m != Mode.HIDDEN
	card.visible = m == Mode.COMPACT
	panel.visible = m == Mode.FULL
	set_process(visible)
	_measure(visible)
	if visible:
		_slow_tick = 0
		refresh()
	if changed:
		mode_changed.emit(m)


## Hidden, card, full panel (when allowed), hidden...
func cycle() -> void:
	var next := (mode + 1) % 3 as Mode
	if next == Mode.FULL and not dev_tools:
		next = Mode.HIDDEN
	set_mode(next)


## F3 and the three-finger tap.
func toggle() -> void:
	cycle()


## The full panel is a sheet for Esc and Android Back.
func is_open() -> bool:
	return mode == Mode.FULL


func close() -> void:
	set_mode(rest_mode)


func show_tab(title: String) -> void:
	current_tab = title
	tab_bar.current_tab = TABS.find(title)
	for t: String in TABS:
		(pages[t] as Control).visible = t == title
	refresh()


func _process(delta: float) -> void:
	frames.push(delta * 1000.0)
	_new_frames += 1
	_since += delta
	if _since >= 1.0 / REFRESH_HZ:
		_since = 0.0
		refresh()


## Re-reads the numbers for what is shown.
func refresh() -> void:
	_read_room()
	if _slow_tick % int(REFRESH_HZ) == 0:  # about once a second
		_thermal = Thermal.state()
		if mode == Mode.FULL and current_tab == "Space" and runtime:
			_cache_bytes = runtime.cache_bytes()
	_slow_tick += 1
	if tools:
		tools.apply_latency()
	if mode == Mode.COMPACT:
		card_label.text = compact_text()
		card_graph.set_samples(frames.values(maxi(_window(2.5), 2)))
	elif mode == Mode.FULL:
		match current_tab:
			"Performance":
				texts["Performance"].text = performance_text()
				perf_graph.set_samples(frames.values(_window(HISTORY_SEC)))
			"Network":
				texts["Network"].text = network_text()
			"Space":
				texts["Space"].text = space_text()
			"Tools":
				_sync_tools()
			"Log":
				_refresh_log()
	_new_frames = 0


# --- Text -----------------------------------------------------------------


func compact_text() -> String:
	var p := Performance
	var lines := PackedStringArray([
		"%d fps · worst %.1f ms" % [p.get_monitor(p.TIME_FPS), frames.max_of(maxi(_new_frames, 1))],
		"cpu %.1f ms · gpu %.1f ms · physics %.1f ms" % [_cpu_ms(), _gpu_ms(), p.get_monitor(p.TIME_PHYSICS_PROCESS) * 1000.0],
		"draws %d · tris %s" % [p.get_monitor(p.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), _si(p.get_monitor(p.RENDER_TOTAL_PRIMITIVES_IN_FRAME))],
		"memory %s · video %s" % [_bytes(p.get_monitor(p.MEMORY_STATIC)), _bytes(p.get_monitor(p.RENDER_VIDEO_MEM_USED))],
	])
	var last := PackedStringArray()
	if _thermal != Thermal.State.UNKNOWN:
		last.append("heat %s" % _thermal_name())
	if rtts.size() > 0 and _room_state() == "joined":
		last.append("rtt %d ms" % roundi(rtts.last()))
	if not last.is_empty():
		lines.append(" · ".join(last))
	return "\n".join(lines)


func performance_text() -> String:
	var p := Performance
	var n := _window(HISTORY_SEC)
	var low := frames.percentile(99.0, n)
	var lines := PackedStringArray([
		"%d fps · average frame %.1f ms" % [p.get_monitor(p.TIME_FPS), frames.mean(n)],
		"Worst frame (10 s) %.1f ms · 1%% low %s" % [frames.max_of(n), "%d fps" % roundi(1000.0 / low) if low > 0.0 else "—"],
		"CPU %.1f ms · GPU %.1f ms" % [_cpu_ms(), _gpu_ms()],
		"Process %.1f ms · physics %.1f ms" % [p.get_monitor(p.TIME_PROCESS) * 1000.0, p.get_monitor(p.TIME_PHYSICS_PROCESS) * 1000.0],
		"Draw calls %d · triangles %s · objects %d" % [
			p.get_monitor(p.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), _si(p.get_monitor(p.RENDER_TOTAL_PRIMITIVES_IN_FRAME)),
			p.get_monitor(p.RENDER_TOTAL_OBJECTS_IN_FRAME)],
		"Nodes %d · memory %s · video %s" % [
			p.get_monitor(p.OBJECT_NODE_COUNT), _bytes(p.get_monitor(p.MEMORY_STATIC)), _bytes(p.get_monitor(p.RENDER_VIDEO_MEM_USED))],
	])
	if quality:
		var why := PackedStringArray()
		for reason: Array in [[quality.hot, "hot"], [quality.power_save, "battery saver"], [quality.idle, "idle"]]:
			if reason[0]:
				why.append(reason[1])
		lines.append("Tier %s · 3D scale %.2f · cap %s%s" % [
			QualityManager.Tier.keys()[quality.tier].to_lower(), quality.render_scale,
			"%d fps" % quality.fps_cap if quality.fps_cap > 0 else "none",
			" (%s)" % ", ".join(why) if not why.is_empty() else ""])
	lines.append("Heat %s%s" % [_thermal_name(), " · start-up %.1f s" % (startup_ms / 1000.0) if startup_ms > 0 else ""])
	lines.append("%s · %s" % [RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_name()])
	return "\n".join(lines)


func network_text() -> String:
	var room := _room()
	var state := _room_state()
	var lines := PackedStringArray(["Room %s%s" % [state, (" · you #%d" % presence.your_id) if state == "joined" else ""]])
	var url := str(runtime.get(&"current_url")) if runtime else ""
	if url != "":
		lines.append("Server %s" % _host(url))
	if room and room.has_method(&"get_stats"):
		var s: Dictionary = room.get_stats()
		lines.append("Protocol v%d · tick %d Hz" % [s.get("protocol", 0), s.get("tick_rate", 0)])
		if rtts.size() > 0:
			lines.append("Round trip %d ms · p95 %d ms" % [roundi(rtts.last()), roundi(rtts.percentile(95.0))])
		var snaps: int = s.get("snapshots", 0)
		lines.append("Snapshots %.1f/s · late %.1f%%" % [
			_rates.get("snapshots", 0.0), 100.0 * s.get("late_snapshots", 0) / maxf(snaps, 1)])
		lines.append("Down %s/s · up %s/s" % [_bytes(_rates.get("bytes_in", 0.0)), _bytes(_rates.get("bytes_out", 0.0))])
		lines.append("Total down %s · up %s" % [_bytes(s.get("bytes_in", 0)), _bytes(s.get("bytes_out", 0))])
	if presence and presence.has_method(&"users"):
		var users: Array = presence.users()
		var shown := 0
		for u: Dictionary in users:
			var r: Node = presence.remote(u.get("id", 0))
			if r and r.visible:
				shown += 1
		lines.append("People %d in the room · %d in view" % [users.size(), shown])
	if tools and tools.latency_ms > 0:
		lines.append("Simulated latency +%d ms" % tools.latency_ms)
	return "\n".join(lines)


func space_text() -> String:
	if runtime == null:
		return "No space"
	var url := str(runtime.get(&"current_url"))
	var file := str(runtime.get(&"current_file"))
	var manifest: Dictionary = runtime.get(&"current_manifest") if runtime.get(&"current_manifest") is Dictionary else {}
	var lines := PackedStringArray([
		"Address %s" % (url if url != "" else (file if file != "" else "start page")),
		"State %s" % SpaceRuntime.State.keys()[int(runtime.get(&"state"))].to_lower(),
	])
	var title := str(manifest.get("name", manifest.get("title", "")))
	if title != "":
		lines.append("Manifest %s · v%s" % [title, manifest.get("version", "?")])
	lines.append("Downloaded spaces %s" % String.humanize_size(_cache_bytes))
	if chunks:
		lines.append("Chunks %d loaded · %d loading" % [chunks.loaded_ids().size(), chunks.in_flight()])
	var info: SpaceInfo = runtime.get(&"current_info")
	if info:
		var ids := PackedStringArray()
		for id: String in info.spawn_points:
			ids.append(id)
		lines.append("Spawn points %s" % (", ".join(ids) if not ids.is_empty() else "none"))
	return "\n".join(lines)


## Everything, for a bug report.
func report() -> String:
	var parts := PackedStringArray([
		"3D Webspace debug report · %s" % Time.get_datetime_string_from_system(true),
		"Version %s · Godot %s · %s %s · %s" % [
			ProjectSettings.get_setting("application/config/version", "dev"), Engine.get_version_info().string,
			OS.get_name(), OS.get_version(), OS.get_model_name()],
		"", "[Performance]", performance_text(),
		"", "[Network]", network_text(),
		"", "[Space]", space_text(),
	])
	if DebugLog.shared:
		var log_lines := DebugLog.shared.lines()
		parts.append_array(["", "[Log]", "\n".join(log_lines.slice(maxi(log_lines.size() - 50, 0)))])
	return "\n".join(parts)


func copy_report() -> void:
	DisplayServer.clipboard_set(report())
	Toast.say(panel.get_parent(), "Report copied")


# --- Input ----------------------------------------------------------------


func _input(event: InputEvent) -> void:
	if event.is_action_pressed(InputActions.TOGGLE_DEBUG):
		toggle()
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenTouch:
		_track_tap(event)


## Three fingers down together, all lifted quickly: one tap.
func _track_tap(e: InputEventScreenTouch) -> void:
	var now := Time.get_ticks_msec()
	if e.pressed:
		if _fingers.is_empty():
			_tap_start_msec = now
			_tap_peak = 0
		_fingers[e.index] = now
		_tap_peak = maxi(_tap_peak, _fingers.size())
		return
	_fingers.erase(e.index)
	if _fingers.is_empty():
		if _tap_peak == 3 and now - _tap_start_msec <= int(tap_max_sec * 1000.0):
			toggle()
		_tap_peak = 0


# --- Building ---------------------------------------------------------------


func _build_card(parent: Control) -> void:
	card = PanelContainer.new()
	card.name = "Card"
	card.theme_type_variation = &"ChipCard"
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.position = Vector2(Ui.dp(8), Ui.dp(120))  # under the top bar
	card.modulate.a = 0.92
	parent.add_child(card)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	card_label = Label.new()
	card_label.name = "Stats"
	card_label.theme_type_variation = &"CaptionLabel"
	box.add_child(card_label)
	card_graph = FrameGraph.new()
	card_graph.custom_minimum_size = Vector2(Ui.dp(220), Ui.dp(36))
	box.add_child(card_graph)
	card.visible = false


func _build_panel(parent: Control) -> void:
	panel = PanelContainer.new()
	panel.name = "Panel"
	panel.theme_type_variation = &"Sheet"
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -Ui.dp(PANEL_WIDTH)
	panel.resized.connect(_fit_panel)
	panel.offset_top = Ui.dp(8)
	panel.offset_right = -Ui.dp(8)
	panel.offset_bottom = -Ui.dp(8)
	parent.add_child(panel)
	panel.visible = false
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", roundi(Ui.dp(8)))
	panel.add_child(outer)
	var head := HBoxContainer.new()
	outer.add_child(head)
	var title := Label.new()
	title.text = "Debug"
	title.theme_type_variation = &"TitleLabel"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var copy := Button.new()
	copy.name = "Copy"
	copy.text = "Copy report"
	copy.theme_type_variation = &"FlatButton"
	copy.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
	copy.pressed.connect(copy_report)
	head.add_child(copy)
	head.add_child(IconButton.make(&"x", "Close (F3)", close))
	tab_bar = TabBar.new()
	tab_bar.clip_tabs = false
	for t: String in TABS:
		tab_bar.add_tab(t)
	tab_bar.tab_changed.connect(func(i: int) -> void: show_tab(TABS[i]))
	var tabs_scroll := ScrollContainer.new()
	tabs_scroll.follow_focus = true
	tabs_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs_scroll.custom_minimum_size.y = Ui.dp(40)
	tabs_scroll.add_child(tab_bar)
	outer.add_child(tabs_scroll)
	var scroll := ScrollContainer.new()
	scroll.follow_focus = true
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(scroll)
	var stack := VBoxContainer.new()
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(stack)
	for t: String in TABS:
		var page := VBoxContainer.new()
		page.name = t
		page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		page.add_theme_constant_override("separation", roundi(Ui.dp(8)))
		page.visible = t == current_tab
		stack.add_child(page)
		pages[t] = page
		if t in ["Performance", "Network", "Space"]:
			if t == "Performance":
				perf_graph = FrameGraph.new()
				perf_graph.custom_minimum_size.y = Ui.dp(96)
				page.add_child(perf_graph)
			var l := Label.new()
			l.theme_type_variation = &"CaptionLabel"
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.custom_minimum_size.x = Ui.dp(PANEL_WIDTH - 64)
			page.add_child(l)
			texts[t] = l
	_build_tools(pages["Tools"])
	log_label = Label.new()
	log_label.name = "LogText"
	log_label.theme_type_variation = &"CaptionLabel"
	log_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	log_label.custom_minimum_size.x = Ui.dp(PANEL_WIDTH - 64)
	pages["Log"].add_child(log_label)


## At most 90% of a narrow window.
func _fit_panel() -> void:
	var room := (panel.get_parent() as Control).size.x
	var want := minf(Ui.dp(PANEL_WIDTH), room * 0.9)
	if absf(-panel.offset_left - want) > 1.0:
		panel.offset_left = -want


func _build_tools(page: VBoxContainer) -> void:
	for spec: Array in [
		["collisions", "Collision shapes", "Reloads the space"],
		["wireframe", "Wireframe", "The first time reloads the space"],
		["markers", "Portal and spawn markers", ""],
	]:
		var row := ToggleRow.new(spec[1], false, spec[2])
		row.name = spec[0]
		row.toggled.connect(_on_tool.bind(spec[0]))
		page.add_child(row)
		tool_rows[spec[0]] = row
	var lat := SliderRow.new("Simulated latency", 0.0, DebugTools.MAX_LATENCY_MS, 50.0, 0.0)
	lat.name = "latency"
	lat.format = func(v: float) -> String: return "+%d ms" % roundi(v)
	lat.value_label.text = lat.format.call(0.0)
	lat.value_changed.connect(func(v: float) -> void: tools.set_latency(roundi(v)))
	page.add_child(lat)
	tool_rows["latency"] = lat
	var buttons := HFlowContainer.new()
	buttons.add_theme_constant_override("h_separation", roundi(Ui.dp(8)))
	buttons.add_theme_constant_override("v_separation", roundi(Ui.dp(8)))
	page.add_child(buttons)
	for spec: Array in [["respawn", "Respawn"], ["reload", "Reload space"], ["clear_cache", "Clear downloads"], ["restore", "Turn all off"]]:
		var b := Button.new()
		b.name = spec[0]
		b.text = spec[1]
		b.custom_minimum_size.y = Ui.dp(Ui.MIN_TOUCH)
		b.pressed.connect(_on_tool_button.bind(spec[0]))
		buttons.add_child(b)
		tool_rows[spec[0]] = b


func _on_tool(on: bool, id: String) -> void:
	match id:
		"collisions":
			tools.set_collisions(on)
		"wireframe":
			tools.set_wireframe(on)
		"markers":
			tools.set_markers(on)


func _on_tool_button(id: String) -> void:
	match id:
		"respawn":
			tools.respawn()
		"reload":
			tools.reload()
		"clear_cache":
			tools.clear_cache(func() -> void: Toast.say(panel.get_parent(), "Downloads cleared"))
		"restore":
			tools.restore()
	_sync_tools()


## Switches follow the tools (they change from outside too: restore()).
func _sync_tools() -> void:
	(tool_rows["collisions"] as ToggleRow).check.set_pressed_no_signal(tools.collisions)
	(tool_rows["wireframe"] as ToggleRow).check.set_pressed_no_signal(tools.wireframe)
	(tool_rows["markers"] as ToggleRow).check.set_pressed_no_signal(tools.markers)
	var lat := tool_rows["latency"] as SliderRow
	if roundi(lat.value) != tools.latency_ms:
		lat.slider.set_value_no_signal(tools.latency_ms)
		lat.value_label.text = lat.format.call(float(tools.latency_ms))


func _refresh_log() -> void:
	var log := DebugLog.shared
	if log == null:
		log_label.text = "The log is not being kept."
		return
	if log.version == _log_version:
		return
	_log_version = log.version
	log_label.text = "\n".join(log.lines())


# --- Readings ---------------------------------------------------------------


func _room() -> Object:
	return presence.get(&"room") if presence else null


func _room_state() -> String:
	return str(presence.get(&"state")) if presence else "idle"


## Round trip sample and traffic rates since the last refresh.
func _read_room() -> void:
	var room := _room()
	if room == null or not room.has_method(&"get_stats"):
		_last_stats = {}
		return
	var rtt: int = room.get_rtt_ms()
	if rtt >= 0:
		rtts.push(rtt)
	var s: Dictionary = room.get_stats()
	var now := Time.get_ticks_usec()
	if not _last_stats.is_empty() and now > _last_stats_usec:
		var dt := (now - _last_stats_usec) / 1e6
		for k in ["bytes_in", "bytes_out", "snapshots"]:
			_rates[k] = maxf(float(s.get(k, 0)) - float(_last_stats.get(k, 0)), 0.0) / dt
	_last_stats = s
	_last_stats_usec = now


## Samples covering the last `sec` seconds at the current frame rate.
func _window(sec: float) -> int:
	return clampi(roundi(sec * maxf(Performance.get_monitor(Performance.TIME_FPS), 1.0)), 1, frames.capacity)


func _measure(on: bool) -> void:
	if on == _measuring or not is_inside_tree():
		return
	_measuring = on
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), on)


func _cpu_ms() -> float:
	if not _measuring:
		return 0.0
	return RenderingServer.get_frame_setup_time_cpu() + RenderingServer.viewport_get_measured_render_time_cpu(get_viewport().get_viewport_rid())


func _gpu_ms() -> float:
	return RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()) if _measuring else 0.0


func _thermal_name() -> String:
	return "unknown" if _thermal == Thermal.State.UNKNOWN else Thermal.State.find_key(_thermal).to_lower()


static func _host(url: String) -> String:
	var rest := url.get_slice("://", 1) if "://" in url else url
	return rest.get_slice("/", 0)


static func _si(n: float) -> String:
	if n >= 1e6:
		return "%.2fM" % (n / 1e6)
	if n >= 1e3:
		return "%.1fk" % (n / 1e3)
	return str(int(n))


static func _bytes(n: float) -> String:
	return String.humanize_size(int(n))
