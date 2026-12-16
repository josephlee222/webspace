class_name DebugOverlay
extends CanvasLayer
## Frame-time overlay: FPS, frame time, draw calls, triangles, memory.
## Toggled with F3 (toggle_debug_overlay action) or a three-finger tap.
## Text refreshes a few times a second so the overlay itself costs nothing
## measurable; the frame-time line shows the worst frame since the last
## refresh, which is what matters for "steady 60 fps".

## Refreshes per second.
@export var refresh_hz := 4.0
## A three-finger tap must lift within this time to count.
@export var tap_max_sec := 0.35

var label: Label
## Optional, shown when set: render scale, fps cap, chunk streaming.
var quality: QualityManager
var chunks: ChunkStreamer

var _since_refresh := 0.0
var _worst_frame_ms := 0.0
var _fingers := {}  # index -> press time (msec)
var _tap_start_msec := 0
var _tap_peak := 0


func _ready() -> void:
	layer = 100
	InputActions.ensure_registered()
	label = Label.new()
	label.name = "Stats"
	label.position = Vector2(16, 48)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	label.add_theme_font_size_override("font_size", 16)
	var safe := SafeArea.new()  # clear of notches and rounded corners
	add_child(safe)
	safe.add_child(label)
	visible = false
	set_process(false)


func toggle() -> void:
	visible = not visible
	set_process(visible)
	_worst_frame_ms = 0.0
	if visible:
		refresh()


func _process(delta: float) -> void:
	_worst_frame_ms = maxf(_worst_frame_ms, delta * 1000.0)
	_since_refresh += delta
	if _since_refresh >= 1.0 / refresh_hz:
		_since_refresh = 0.0
		refresh()
		_worst_frame_ms = 0.0


## Rebuilds the text from the engine's monitors.
func refresh() -> void:
	var p := Performance
	label.text = "\n".join(PackedStringArray([
		"%d fps   worst frame %.1f ms" % [p.get_monitor(p.TIME_FPS), _worst_frame_ms],
		"cpu %.1f ms   physics %.1f ms" % [
			p.get_monitor(p.TIME_PROCESS) * 1000.0, p.get_monitor(p.TIME_PHYSICS_PROCESS) * 1000.0],
		"draw calls %d   triangles %s" % [
			p.get_monitor(p.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			_si(p.get_monitor(p.RENDER_TOTAL_PRIMITIVES_IN_FRAME))],
		"objects %d   nodes %d" % [
			p.get_monitor(p.RENDER_TOTAL_OBJECTS_IN_FRAME), p.get_monitor(p.OBJECT_NODE_COUNT)],
		"memory %s   video %s" % [
			_bytes(p.get_monitor(p.MEMORY_STATIC)), _bytes(p.get_monitor(p.RENDER_VIDEO_MEM_USED))],
		"%s · %s" % [RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_name()],
		_runtime_line(),
	]))


func _runtime_line() -> String:
	var parts := PackedStringArray()
	if quality:
		parts.append("3D scale %.2f   tier %s   cap %s" % [
			quality.render_scale,
			QualityManager.Tier.keys()[quality.tier].to_lower(),
			"%d fps" % quality.fps_cap if quality.fps_cap > 0 else "none"])
	if chunks:
		parts.append("chunks %d loaded, %d loading" % [chunks.loaded_ids().size(), chunks.in_flight()])
	return "   ".join(parts)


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


static func _si(n: float) -> String:
	if n >= 1e6:
		return "%.2fM" % (n / 1e6)
	if n >= 1e3:
		return "%.1fk" % (n / 1e3)
	return str(int(n))


static func _bytes(n: float) -> String:
	return String.humanize_size(int(n))
