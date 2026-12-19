class_name DebugModel
extends ScreenModel
## What the debug menu shows (plan M6.17; a Screen with a model since S5):
## frame times, the room's numbers, the open space, the log, and the debug
## tools' switches. DebugMenu feeds it a frame time every frame and calls
## refresh() REFRESH_HZ times a second; the card (DebugCard) and the panel
## (DebugScreen) only show `texts` and the graphs' samples.
##
## The app's parts are duck-typed so tests can hand in stubs.

## A line to show for a moment ("Report copied").
signal note(text: String)

const TABS := ["Performance", "Network", "Space", "Logic", "Tools", "Log"]
const REFRESH_HZ := 4.0
## Seconds of frame times in the Performance graph and the 1% low.
const HISTORY_SEC := 10.0
## Seconds of frame times on the card's graph.
const CARD_SEC := 2.5

var quality: QualityManager
var chunks: ChunkStreamer
var runtime: Object  # SpaceRuntime
var presence: Object  # PresenceSync
var tools: DebugTools
## The open space's logic (SpaceLogic) and the server's view of it (LogicProbe).
var logic: Object
var probe: LogicProbe
## The Logic tab: [kind, name, value] rows, [time, event] rows, and where
## they come from.
var logic_rows: Array = []
var logic_events: Array = []
var logic_source := ""
## Process start to the first frame, ms (0 = not known yet).
var startup_ms := 0
## The viewport whose render time is measured (DebugMenu sets it).
var viewport_rid: RID
var measuring := false

var frames := SampleRing.new(1200)
var rtts := SampleRing.new(120)  # 30 s at 4 Hz
var current_tab := "Performance"
## What each part shows: "card" and the tab titles -> text.
var texts := {}
## The card's and the Performance tab's frame times.
var card_samples := PackedFloat32Array()
var perf_samples := PackedFloat32Array()

var _new_frames := 0
var _rates := {}  # bandwidth and snapshot rates since the last refresh
var _last_stats := {}
var _last_stats_usec := 0
var _log_version := -1
var _thermal := Thermal.State.UNKNOWN
var _slow_tick := 0  # refreshes since the last slow read (heat, disk)
var _cache_bytes := 0


## Hands in what the tabs read and the tools change.
func attach(rt: Object, pr: Object, respawner: Object) -> void:
	runtime = rt
	presence = pr
	if tools:
		tools.attach(rt, pr, respawner)


## One frame's time.
func sample(delta: float) -> void:
	frames.push(delta * 1000.0)
	_new_frames += 1


func show_tab(title: String) -> void:
	current_tab = title
	if title == "Space" and runtime:
		_cache_bytes = runtime.cache_bytes()  # fresh on opening, then once a second
	refresh(true)


## Re-reads the numbers for what is shown: the card (`full` false) or the
## panel's current tab.
func refresh(full: bool) -> void:
	_read_room()
	if _slow_tick % int(REFRESH_HZ) == 0:  # about once a second
		_thermal = Thermal.state()
		if full and current_tab == "Space" and runtime:
			_cache_bytes = runtime.cache_bytes()
	_slow_tick += 1
	if tools:
		tools.apply_latency()
	if not full:
		texts["card"] = compact_text()
		card_samples = frames.values(maxi(_window(CARD_SEC), 2))
	else:
		match current_tab:
			"Performance":
				texts["Performance"] = performance_text()
				perf_samples = frames.values(_window(HISTORY_SEC))
			"Network":
				texts["Network"] = network_text()
			"Space":
				texts["Space"] = space_text()
			"Logic":
				_read_logic()
			"Log":
				texts["Log"] = _log_text()
	_new_frames = 0
	notify_changed()
	flush()


## A reading started (the card or panel shows): forget old frame counts.
func restart() -> void:
	_slow_tick = 0


# --- Tools ------------------------------------------------------------------


func set_tool(id: String, on: bool) -> void:
	match id:
		"collisions":
			tools.set_collisions(on)
		"wireframe":
			tools.set_wireframe(on)
		"markers":
			tools.set_markers(on)
	notify_changed()


func run_tool(id: String) -> void:
	match id:
		"respawn":
			tools.respawn()
		"reload":
			tools.reload()
		"clear_cache":
			tools.clear_cache(func() -> void: note.emit("Downloads cleared"))
		"restore":
			tools.restore()
	notify_changed()
	flush()


func set_latency(ms: int) -> void:
	tools.set_latency(ms)


func copy_report() -> void:
	DisplayServer.clipboard_set(report())
	note.emit("Report copied")


## The admin token for the server's view of the logic (this run only).
func set_admin_token(token: String) -> void:
	if probe:
		probe.token = token.strip_edges()
		probe.forget()
	refresh(true)


# --- Logic ------------------------------------------------------------------


## Fills the Logic tab: the server's view when it answers (private values
## and its event log), else what the room sent this app.
func _read_logic() -> void:
	var origin := _room_origin()
	if probe and presence and _slow_tick % int(REFRESH_HZ) == 0:
		probe.ask(origin, String(presence.room_space), int(presence.room_instance))
	var server: Dictionary = probe.result if probe and probe.error == "" else {}
	if not server.is_empty():
		logic_source = tr("Server view, private values included · %s") % String(server.get("status", ""))
		_server_rows(server)
		return
	logic_rows = _app_rows()
	logic_events = []
	if logic:
		for line: String in logic.events:
			logic_events.append([line.get_slice(" ", 0), line.substr(line.find(" ") + 1)])
	if logic == null or logic.def == null:
		logic_source = tr("This space has no logic")
	elif probe and probe.error != "":
		logic_source = tr("What this app was sent · server view: %s") % tr(probe.error)
	elif probe and not probe.can_ask(origin):
		logic_source = tr("What this app was sent · the server's view needs a space on this computer or the admin token")
	else:
		logic_source = tr("What this app was sent")


func _server_rows(server: Dictionary) -> void:
	var st: Dictionary = server.get("state", {}) if server.get("state") is Dictionary else {}
	var rows: Array = []
	# Saved values (v0.3) outlive the room: their kind reads "saved var".
	var saved: Dictionary = st.get("saved", {}) if st.get("saved") is Dictionary else {}
	_add_rows(rows, "var", st.get("vars", {}), _names(saved.get("vars")))
	var players: Dictionary = st.get("players", {}) if st.get("players") is Dictionary else {}
	var saved_pvars := _names(saved.get("player_vars"))
	for who: String in players:
		_add_rows(rows, "player " + who, players[who], saved_pvars)
	_add_rows(rows, "state", st.get("states", {}))
	var timers: Dictionary = st.get("timers", {}) if st.get("timers") is Dictionary else {}
	var saved_timers := _names(saved.get("timers"))
	for t: String in timers:
		# Keyed timers are listed as name[key].
		var kind := "saved timer" if saved_timers.has(t.get_slice("[", 0)) else "timer"
		rows.append([kind, t, "%.1f s" % float(timers[t])])
	logic_rows = rows
	logic_events = []
	for line: Variant in server.get("events", []):
		var text := str(line)
		logic_events.append([text.get_slice(" ", 0), text.substr(text.find(" ") + 1)])


func _app_rows() -> Array:
	var rows: Array = []
	if logic == null:
		return rows
	_add_rows(rows, "var", logic.vars)
	var names := {}
	if presence:
		for u: Dictionary in presence.users():
			names[int(u.id)] = String(u.name)
	for id: int in logic.players:
		_add_rows(rows, "player " + names.get(id, "#%d" % id), logic.players[id])
	_add_rows(rows, "state", logic.machines)
	var now: float = presence.now_unix() if presence else Time.get_unix_time_from_system()
	for t: String in logic.timers:
		var td: Dictionary = logic.timers[t]
		var left := maxf(int(td.get("end_ms", 0)) / 1000.0 - now, 0.0) if td.get("running", false) else 0.0
		rows.append(["timer", t, "%.1f s" % left if td.get("running", false) else "stopped"])
	return rows


static func _add_rows(rows: Array, kind: String, values: Variant, saved := {}) -> void:
	if not values is Dictionary:
		return
	var keys: Array = (values as Dictionary).keys()
	keys.sort()
	for k: Variant in keys:
		var text: String = JSON.stringify(values[k]) if not values[k] is String else values[k]
		rows.append(["saved " + kind if saved.has(str(k)) else kind, str(k), text])


## A set of the names in a JSON list (anything else: none).
static func _names(list: Variant) -> Dictionary:
	var out := {}
	if list is Array:
		for n: Variant in list:
			out[str(n)] = true
	return out


func _room_origin() -> String:
	var session := String(presence.room_session) if presence else ""
	if session == "" or not ClassDB.class_exists("WebspaceUrl"):
		return ""
	var u: Dictionary = ClassDB.class_call_static("WebspaceUrl", "parse", session)
	return String(u.get("origin", ""))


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
		var own := 0
		for u: Dictionary in users:
			var r: Node = presence.remote(u.get("id", 0))
			if r and r.visible:
				shown += 1
			if r and r.get(&"wearing_custom"):
				own += 1
		lines.append("People %d in the room · %d in view · %d in their own avatar" % [users.size(), shown, own])
	if presence and presence.has_method(&"avatar_share"):
		var share: Dictionary = presence.avatar_share()
		if share.state != "none":
			lines.append("Your avatar %s%s" % [share.state, (" · " + share.message) if share.message != "" else ""])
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


func _log_text() -> String:
	var log := DebugLog.shared
	if log == null:
		return "The log is not being kept."
	if log.version == _log_version and texts.has("Log"):
		return texts["Log"]
	_log_version = log.version
	return "\n".join(log.lines())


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


func _cpu_ms() -> float:
	if not measuring:
		return 0.0
	return RenderingServer.get_frame_setup_time_cpu() + RenderingServer.viewport_get_measured_render_time_cpu(viewport_rid)


func _gpu_ms() -> float:
	return RenderingServer.viewport_get_measured_render_time_gpu(viewport_rid) if measuring else 0.0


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
