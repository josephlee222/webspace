class_name PortalSounds
extends Node
## Portal sounds (v0.3 M16.7): the loop a style names plays from the portal
## (3D, on the Space bus), but only for the NEAREST portals within RANGE of
## the camera, so a hall of portals stays a murmur and costs three voices.
## The style's enter sound plays when someone goes through.
##
## A sound is a built-in name (PortalSynth, made on a worker thread) or an
## .ogg file in the space folder, at most Contract.MAX_PORTAL_SOUND_BYTES,
## fetched through the asset cache and decoded on a worker. SpacePortals owns it.

## Loops playing at once.
const NEAREST := 3
## Loops start inside this distance (m) and fade out by it.
const RANGE := 16.0
## How often the nearest portals are picked again (s).
const PICK_EVERY := 0.25
const LOOP_DB := -8.0
const ENTER_DB := -4.0
const UNIT_SIZE := 3.0
const PRIORITY := -10  # after the scene and chunks

## SpaceRuntime.fetch_asset / release_asset and the space's allowed
## origins (tests swap them).
var fetch: Callable
var release: Callable
var origins := Callable()
## Portals with a loop, for tests and the debug menu.
var sources: Array[Portal] = []
## Sounds by built-in name or file URL, once made or decoded (files are
## dropped with the space; built-ins stay).
var streams := {}

var _voices: Array[AudioStreamPlayer3D] = []
var _playing := {}  # Portal -> voice
var _enter: AudioStreamPlayer
var _wait := 0.0
var _gen := 0
var _asked := {}  # key -> true while it is being made or fetched
var _loops := {}  # file URL -> a looping copy of its stream


func _ready() -> void:
	for i in NEAREST:
		var v := AudioStreamPlayer3D.new()
		v.name = "Loop%d" % i
		v.bus = Sfx.SPACE
		v.volume_db = LOOP_DB
		v.unit_size = UNIT_SIZE
		v.max_distance = RANGE
		v.attenuation_filter_cutoff_hz = 20500.0  # no muffling: cheaper
		add_child(v)
		_voices.append(v)
	_enter = AudioStreamPlayer.new()
	_enter.name = "Enter"
	_enter.bus = Sfx.SPACE
	_enter.volume_db = ENTER_DB
	add_child(_enter)
	set_process(false)


## A portal in the open space: loads the sounds its style names.
func add(p: Portal) -> void:
	if p.style == null:
		return
	for name in [p.style.sound, p.style.enter_sound]:
		if name != "":
			_load(_key(p, name))
	if p.style.sound != "" and not sources.has(p):
		sources.append(p)
		p.tree_exiting.connect(_forget.bind(p), CONNECT_ONE_SHOT)
		set_process(true)


## The space closed: every loop stops.
func clear() -> void:
	_gen += 1
	_asked.clear()
	_loops.clear()
	for key: String in streams.keys():
		if not PortalSynth.knows(key):
			streams.erase(key)
	sources.clear()
	_playing.clear()
	for v in _voices:
		v.stop()
		v.stream = null
	set_process(false)


## Someone went through `p`: its enter sound.
func entered(p: Portal) -> void:
	if p.style == null or p.style.enter_sound == "":
		return
	var stream: AudioStream = streams.get(_key(p, p.style.enter_sound))
	if stream:
		_enter.stream = stream
		_enter.play()


## The portals (of `list`) whose loops should play for a listener at `at`:
## open ones within RANGE, nearest first, at most NEAREST.
static func nearest(list: Array[Portal], at: Vector3) -> Array[Portal]:
	var near: Array[Portal] = []
	for p in list:
		if p.active and p.is_inside_tree() and p.global_position.distance_to(at) < RANGE:
			near.append(p)
	near.sort_custom(func(a: Portal, b: Portal) -> bool:
		return a.global_position.distance_squared_to(at) < b.global_position.distance_squared_to(at))
	return near.slice(0, NEAREST)


func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0:
		return
	_wait = PICK_EVERY
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam:
		pick(cam.global_position)


## Gives the nearest portals' loops a voice; others stop. A portal keeps
## its voice while it stays among the nearest, so nothing restarts.
func pick(at: Vector3) -> void:
	var want := nearest(sources, at)
	for p: Portal in _playing.keys():
		if not want.has(p) or not is_instance_valid(p):
			(_playing[p] as AudioStreamPlayer3D).stop()
			_playing.erase(p)
	for p in want:
		if _playing.has(p):
			continue
		var stream := _loop_of(_key(p, p.style.sound))
		var v := _free_voice()
		if stream == null or v == null:
			continue
		v.stream = stream
		v.global_position = p.global_position + Vector3(0, p.size.y * 0.5, 0)
		v.play()
		_playing[p] = v


## The stream to loop: built-ins loop already; a file gets a looping copy.
func _loop_of(key: String) -> AudioStream:
	var stream: AudioStream = streams.get(key)
	if stream is AudioStreamOggVorbis and not (stream as AudioStreamOggVorbis).loop:
		if not _loops.has(key):
			var copy := stream.duplicate() as AudioStreamOggVorbis
			copy.loop = true
			_loops[key] = copy
		return _loops[key]
	return stream


func _free_voice() -> AudioStreamPlayer3D:
	for v in _voices:
		if not _playing.values().has(v):
			return v
	return null


func _forget(p: Portal) -> void:
	sources.erase(p)
	if _playing.has(p):
		(_playing[p] as AudioStreamPlayer3D).stop()
		_playing.erase(p)


## A built-in name, or the .ogg's URL resolved against the scene file.
static func _key(p: Portal, name: String) -> String:
	if PortalSynth.knows(name) or name == "none":
		return name
	if p.asset_base == "" or not ClassDB.class_exists("WebspaceUrl"):
		return ""
	var r: Dictionary = ClassDB.class_call_static("WebspaceUrl", "resolve", p.asset_base, name)
	return r.url if r.get("ok", false) else ""


func _load(key: String) -> void:
	if key in ["", "none"] or streams.has(key) or _asked.has(key):
		return
	_asked[key] = true
	var gen := _gen
	if PortalSynth.knows(key):
		WorkerThreadPool.add_task(_make.bind(get_instance_id(), gen, key), false, "portal sound")
		return
	if not fetch.is_valid():
		return
	var allowed: Array = origins.call() if origins.is_valid() else []
	var r: Dictionary = await fetch.call(key, "", 0, PRIORITY, allowed, Contract.MAX_PORTAL_SOUND_BYTES)
	if not r.ok:
		print("webspace: portal sound %s: %s" % [key, r.message])
		return
	WorkerThreadPool.add_task(_decode.bind(get_instance_id(), gen, key, String(r.path), String(r.pin)), false,
		"portal sound")


## Worker thread: a built-in. Static, and handed back by id, so a space
## (or a test) that goes away meanwhile is no problem.
static func _make(id: int, gen: int, key: String) -> void:
	_deliver.call_deferred(id, gen, key, PortalSynth.make(key), "")


## Worker thread: one .ogg file.
static func _decode(id: int, gen: int, key: String, path: String, pin: String) -> void:
	var stream := LogicSounds.decode(FileAccess.get_file_as_bytes(path)) as AudioStreamOggVorbis
	_deliver.call_deferred(id, gen, key, stream, pin)


static func _deliver(id: int, gen: int, key: String, stream: AudioStream, pin: String) -> void:
	var me := instance_from_id(id) as PortalSounds
	if me:
		me._got(gen, key, stream, pin)


func _got(gen: int, key: String, stream: AudioStream, pin: String) -> void:
	if pin != "" and release.is_valid():
		release.call(pin)
	if stream and (gen == _gen or PortalSynth.knows(key)):
		streams[key] = stream  # built-ins outlive the space
		_wait = 0.0  # pick again now it can play
