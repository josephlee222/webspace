class_name DebugMenu
extends CanvasLayer
## The debug menu (plan M6.17; split in S5): F3 (toggle_debug_overlay) or a
## three-finger tap cycles hidden, the small card (DebugCard) and the full
## panel (route `debug`, DebugScreen). Release builds show only the card
## (Settings > Display > Show frame rate) unless Settings > About >
## Developer tools is on. This feeds the DebugModel and decides what shows.
##
## Cost: frame times go into a ring every frame (one store); text, graphs and
## numbers refresh DebugModel.REFRESH_HZ times a second and only for what is
## shown. Hidden, it does no work at all.

signal mode_changed(mode: Mode)

enum Mode { HIDDEN, COMPACT, FULL }

const ROUTE := &"debug"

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

var model: DebugModel
var tools: DebugTools
var card: DebugCard

var _since := 0.0
var _fingers := {}  # index -> press time (msec)
var _tap_start_msec := 0
var _tap_peak := 0


func _init() -> void:
	name = "Debug"
	layer = 100


## Settings: Display > Show frame rate, and About > Developer tools.
func bind_settings() -> void:
	Settings.on(self, UserSettings.SHOW_FPS, func(v: Variant) -> void:
		rest_mode = Mode.COMPACT if bool(v) else Mode.HIDDEN
		if mode != Mode.FULL and not "--debug-overlay" in OS.get_cmdline_user_args():
			set_mode(rest_mode))
	Settings.on(self, UserSettings.DEV_TOOLS, func(v: Variant) -> void: dev_tools = bool(v) or not OS.has_feature("template"))


func _ready() -> void:
	InputActions.ensure_registered()
	model = Router.model(ROUTE)
	tools = DebugTools.new()
	add_child(tools)
	model.tools = tools
	var probe := LogicProbe.new()
	probe.name = "LogicProbe"
	add_child(probe)
	model.probe = probe
	probe.answered.connect(model.refresh.bind(true))
	model.viewport_rid = get_viewport().get_viewport_rid()
	var safe := SafeArea.new()  # clear of notches and rounded corners
	safe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(safe)
	card = DebugCard.new()
	safe.add_child(card)
	Bind.on(card, model.changed, func() -> void: card.render(model))
	Router.route_changed.connect(_on_route)
	set_process(false)


func _exit_tree() -> void:
	_measure(false)


## Hands in what the tabs read and the tools change.
func attach(rt: Object, pr: Object, respawner: Object) -> void:
	model.attach(rt, pr, respawner)


func set_mode(m: Mode) -> void:
	if m == Mode.FULL and not dev_tools:
		m = Mode.COMPACT
	var changed := m != mode
	mode = m
	card.visible = m == Mode.COMPACT
	if m == Mode.FULL and not Router.is_open(ROUTE):
		Router.open(ROUTE)
	elif m != Mode.FULL and Router.is_open(ROUTE):
		Router.close(ROUTE)
	set_process(m != Mode.HIDDEN)
	_measure(m != Mode.HIDDEN)
	if m != Mode.HIDDEN:
		model.restart()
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


func close() -> void:
	set_mode(rest_mode)


## Re-reads the numbers for what is shown.
func refresh() -> void:
	model.refresh(mode == Mode.FULL)


func _process(delta: float) -> void:
	model.sample(delta)
	_since += delta
	if _since >= 1.0 / DebugModel.REFRESH_HZ:
		_since = 0.0
		refresh()


## Back, Esc or the panel's close button closed the route.
func _on_route(id: StringName, open: bool) -> void:
	if id == ROUTE and not open and mode == Mode.FULL:
		set_mode(rest_mode)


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


func _measure(on: bool) -> void:
	if on == model.measuring or not is_inside_tree():
		return
	model.measuring = on
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), on)
