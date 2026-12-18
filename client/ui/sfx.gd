extends Node
## Sound buses and interface sounds (v0.3 M13.18, M13.21), registered as the
## `Sfx` autoload.
##
## Buses: Master, with Space (a space's own sounds: LogicSounds) and
## Interface (these sounds) sending to it, so Settings > Sound can turn each
## down on its own. The kit reads no settings: AppSettings calls
## set_volume() and mute_in_background.
##
## Interface sounds are short tones made here (no files): tap (any button),
## open and close (an overlay in UiStack), success (a right answer). They are
## quiet (QUIET_DB) and off by default (the Interface volume starts at 0).
## At most one plays per frame, the most important one, so a button that
## opens a sheet plays "open", not a tap on top of it.
##
##     Sfx.play(&"success")
##     Sfx.set_volume(Sfx.SPACE, 0.5)

## Bus names.
const MASTER := &"Master"
const SPACE := &"Space"
const INTERFACE := &"Interface"
## Interface sounds sit this far under full scale before the bus volume.
const QUIET_DB := -14.0
const MIX_RATE := 22050
const VOICES := 2
## Kind -> priority (higher wins within a frame).
const KINDS := {&"tap": 0, &"close": 1, &"open": 2, &"success": 3}

## Silence everything while the app is in the background (the window lost
## focus on desktop, the app paused on phones).
var mute_in_background := true:
	set(v):
		mute_in_background = v
		if is_inside_tree():
			_apply_background()

var _volumes := {MASTER: 1.0, SPACE: 1.0, INTERFACE: 1.0}  # bus -> 0..1
var _streams := {}  # kind -> AudioStreamWAV, made on first use
var _voices: Array[AudioStreamPlayer] = []
var _next := 0
var _pending := &""
var _in_background := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	ensure_buses()
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		p.name = "Voice%d" % i
		p.bus = INTERFACE
		p.volume_db = QUIET_DB
		add_child(p)
		_voices.append(p)
	get_tree().node_added.connect(_on_node_added)
	UiStack.opened.connect(func(_n: Node) -> void: play(&"open"))
	UiStack.closed.connect(func(_n: Node) -> void: play(&"close"))
	set_process(false)


## Adds the Space and Interface buses under Master when they are missing.
static func ensure_buses() -> void:
	for bus: StringName in [SPACE, INTERFACE]:
		if AudioServer.get_bus_index(bus) < 0:
			AudioServer.add_bus()
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, bus)
			AudioServer.set_bus_send(i, MASTER)


## Sets a bus's volume, 0 (silent) to 1 (full).
func set_volume(bus: StringName, linear: float) -> void:
	var i := AudioServer.get_bus_index(bus)
	if i < 0:
		return
	_volumes[bus] = clampf(linear, 0.0, 1.0)
	AudioServer.set_bus_volume_linear(i, maxf(_volumes[bus], 0.0001))
	_apply_mute(bus)


func volume(bus: StringName) -> float:
	return _volumes.get(bus, 0.0)


## Plays an interface sound (a KINDS name) at the end of this frame, unless
## a more important one also asked; nothing while Interface is silent.
func play(kind: StringName) -> void:
	if not KINDS.has(kind) or volume(INTERFACE) <= 0.0:
		return
	if _pending == &"" or KINDS[kind] > KINDS[_pending]:
		_pending = kind
	set_process(true)


## The sound last chosen to play this frame (tests).
func pending() -> StringName:
	return _pending


func _process(_delta: float) -> void:
	set_process(false)
	if _pending == &"":
		return
	var p := _voices[_next]
	_next = (_next + 1) % _voices.size()
	p.stream = stream(_pending)
	p.play()
	_pending = &""


## The tone for `kind`, made once.
func stream(kind: StringName) -> AudioStreamWAV:
	if not _streams.has(kind):
		_streams[kind] = _tone(kind)
	return _streams[kind]


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED:
			_in_background = true
			_apply_background()
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_APPLICATION_RESUMED:
			_in_background = false
			_apply_background()


## For tests: as if the app went to the background (or came back).
func set_in_background(on: bool) -> void:
	_in_background = on
	_apply_background()


func _apply_background() -> void:
	_apply_mute(MASTER)


func _apply_mute(bus: StringName) -> void:
	var silent: bool = _volumes[bus] <= 0.0 or (bus == MASTER and mute_in_background and _in_background)
	AudioServer.set_bus_mute(AudioServer.get_bus_index(bus), silent)


## Every button taps when pressed.
func _on_node_added(n: Node) -> void:
	if n is BaseButton and not (n as BaseButton).pressed.is_connected(_tap):
		(n as BaseButton).pressed.connect(_tap)


func _tap() -> void:
	play(&"tap")


## Notes (Hz from, Hz to, seconds) for each kind: soft sine tones with a
## quick attack and an exponential fade.
const NOTES := {
	&"tap": [[1400.0, 1300.0, 0.035]],
	&"open": [[520.0, 780.0, 0.09]],
	&"close": [[780.0, 520.0, 0.09]],
	&"success": [[660.0, 660.0, 0.08], [990.0, 990.0, 0.16]],
}


static func _tone(kind: StringName) -> AudioStreamWAV:
	var data := PackedByteArray()
	for note: Array in NOTES[kind]:
		var count := int(float(note[2]) * MIX_RATE)
		var phase := 0.0
		var start := data.size()
		data.resize(start + count * 2)
		for s in count:
			var t := float(s) / count
			var hz := lerpf(note[0], note[1], t)
			phase += TAU * hz / MIX_RATE
			var attack := minf(1.0, s / (0.004 * MIX_RATE))
			var level := attack * exp(-5.0 * t)
			data.encode_s16(start + s * 2, int(sin(phase) * level * 32767.0 * 0.8))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = MIX_RATE
	w.stereo = false
	w.data = data
	return w
