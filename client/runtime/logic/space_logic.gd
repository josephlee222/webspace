class_name SpaceLogic
extends Node
## Space logic in the app (v0.2 M10.11–M10.13): reads the space's public
## logic.json, draws the state the room sends (PresenceSync.logic_received)
## and sends what the visitor presses. The rules run on the server; this
## node only changes the scene (LogicScene), plays sounds (LogicSounds) and
## passes the room's notices on as signals for the HUD:
##
##     toast_requested(text)        a short notice (Snackbar, labelled with the space)
##     chat_requested(text)         a chat line from the space
##     portal_offered(url, title)   a portal on the portal card (the visitor taps to go)
##
## Without a room that speaks logic (offline, an old server, a local file)
## things stay as logic.json starts them and status() says why, so the HUD
## can show "Interactive parts need a connection" instead of a dead button.

signal changed
signal toast_requested(text: String)
signal chat_requested(text: String)
signal portal_offered(url: String, title: String)
## The visitor pressed an interactable (shown at once, before the room answers).
signal pressed(name: String)

enum Status { NONE, OFFLINE, OFF, ON, PAUSED }

const MAX_EVENTS := 50
const LOGIC_PRIORITY := -5

var runtime: SpaceRuntime
var presence: PresenceSync
var scene: LogicScene
var sounds: LogicSounds
var def: LogicDef
## The room's last word (the debug menu's Logic page).
var vars := {}
var players := {}  # user id -> {name: value}
var machines := {}
var timers := {}
var paused := false
## Received a logic state since joining the room.
var live := false
## The last events seen here, newest last: "12:01:03 toast Hello".
var events: PackedStringArray = []

var _gen := 0


func _init() -> void:
	name = "Logic"
	scene = LogicScene.new()
	scene.name = "Scene"
	add_child(scene)
	sounds = LogicSounds.new()
	sounds.name = "Sounds"
	add_child(sounds)


func attach(rt: SpaceRuntime, p: PresenceSync, space_lights: SpaceLights) -> void:
	runtime = rt
	presence = p
	scene.lights = space_lights
	scene.clock = p.now_unix
	sounds.fetch = rt.fetch_asset
	sounds.release = rt.release_asset
	rt.loaded.connect(_on_loaded)
	rt.closed.connect(clear)
	if rt.chunks:
		rt.chunks.chunk_loaded.connect(func(_id: String, root: Node3D) -> void: scene.add_root(root))
	p.logic_received.connect(handle)
	p.room_state_changed.connect(_on_room_state)


## What the visitor can expect from the space's interactive parts.
func status() -> Status:
	if def == null:
		return Status.NONE
	if presence == null or presence.state != "joined":
		return Status.OFFLINE
	if not live:
		# In a room, but it never sent logic: an old server, or logic off there.
		return Status.OFF
	return Status.PAUSED if paused else Status.ON


## A note for the visitor when pressing can't work, else "".
func status_note() -> String:
	match status():
		Status.OFFLINE:
			return "Interactive parts need a connection"
		Status.OFF:
			return "Interactive parts are off on this server"
		Status.PAUSED:
			return "Interactive parts are paused"
	return ""


func clear() -> void:
	_gen += 1
	def = null
	live = false
	paused = false
	vars.clear()
	players.clear()
	machines.clear()
	timers.clear()
	events.clear()
	scene.clear()
	sounds.clear()
	if scene.lights:
		scene.lights.clear_overrides()
	changed.emit()


## The interactables within reach of `at` (world position), nearest first.
func in_reach(at: Vector3) -> PackedStringArray:
	var found: Array = []
	if def:
		for name: String in def.interactables:
			var it: Dictionary = def.interactables[name]
			var d := at.distance_to(scene.to_world(it.at))
			if d <= it.range:
				found.append([d, name])
	found.sort()
	var out := PackedStringArray()
	for f: Array in found:
		out.append(f[1])
	return out


## An interactable's prompt ("Press"), or a default.
func prompt(name: String) -> String:
	var p: String = def.interactables[name].prompt if def and def.interactables.has(name) else ""
	return p if p != "" else "Interact"


## Where an interactable is, in the world.
func position_of(name: String) -> Vector3:
	return scene.to_world(def.interactables[name].at) if def and def.interactables.has(name) else Vector3.ZERO


## The nodes a visitor can tap for `name` (its `nodes`).
func nodes_of(name: String) -> Array[Node3D]:
	if def == null or not def.interactables.has(name):
		return []
	return scene.nodes_named(def.interactables[name].nodes)


## Presses an interactable: the room decides what happens. False when the
## room can't hear it (status_note() says why).
func interact(name: String) -> bool:
	if def == null or not def.interactables.has(name):
		return false
	pressed.emit(name)
	scene.pulse(nodes_of(name))
	if status() != Status.ON or presence.room == null:
		return false
	_log("press %s" % name)
	return presence.room.send_logic_input("interact", name)


## A "logic" or "logic_effect" event of RoomConnection.poll().
func handle(e: Dictionary) -> void:
	if e.get("type") == "logic_effect":
		_effect(e)
		return
	if e.get("type") != "logic":
		return
	var was := status()
	live = true
	paused = bool(e.get("paused", false))
	if e.get("full", false):
		vars.clear()
		players.clear()
		machines.clear()
		timers.clear()
		scene.reset()
	vars.merge(e.get("vars", {}), true)
	machines.merge(e.get("machines", {}), true)
	timers.merge(e.get("timers", {}), true)
	var ps: Dictionary = e.get("players", {})
	for id: int in ps:
		if not players.has(id):
			players[id] = {}
		(players[id] as Dictionary).merge(ps[id], true)
	for id: int in e.get("gone", []):
		players.erase(id)
	var things: Dictionary = e.get("things", {})
	for name: String in things:
		scene.apply_thing(name, things[name])
	var lights: Dictionary = e.get("lights", {})
	for name: String in lights:
		scene.apply_light(name, lights[name])
	if was != status() or e.get("full", false):
		changed.emit()


func _effect(e: Dictionary) -> void:
	var kind := String(e.get("kind", ""))
	var text := String(e.get("text", ""))
	_log("%s %s" % [kind, text if text != "" else String(e.get("name", e.get("url", "")))])
	match kind:
		"toast":
			if text != "":
				toast_requested.emit(text)
		"chat":
			if text != "":
				chat_requested.emit(text)
		"sound":
			sounds.play(String(e.get("name", "")))
		"teleport":
			var spawn := String(e.get("name", ""))
			var info := runtime.current_info if runtime else null
			if info and info.spawn_points.has(spawn):
				runtime.teleport_requested.emit(info.pick_spawn(spawn))
		"portal":
			var url := _resolve(String(e.get("url", "")))
			if url != "":
				portal_offered.emit(url, text)


func _on_loaded(_url: String, m: Dictionary, root: Node3D, _at: Transform3D, _info: SpaceInfo) -> void:
	clear()
	scene.add_root(root)
	var logic_url := String(m.get("logic", ""))
	if logic_url == "":
		return
	var gen := _gen
	var origins: Array = m.get("allowed_origins", [])
	var r: Dictionary = await runtime.fetch_asset(logic_url, "", 0, LOGIC_PRIORITY, origins, LogicDef.MAX_BYTES)
	if gen != _gen:
		runtime.release_asset(r.get("pin", ""))
		return
	if not r.ok:
		print("webspace: logic.json: %s" % r.message)
		return
	WorkerThreadPool.add_task(_parse.bind(gen, String(r.path), String(r.pin), String(m.get("url", "")), origins))


## Worker thread: reads and checks logic.json.
func _parse(gen: int, path: String, pin: String, base: String, origins: Array) -> void:
	var d := LogicDef.parse(FileAccess.get_file_as_string(path))
	_parsed.call_deferred(gen, d, pin, base, origins)


func _parsed(gen: int, d: LogicDef, pin: String, base: String, origins: Array) -> void:
	runtime.release_asset(pin)
	if gen != _gen:
		return
	if d == null:
		print("webspace: logic.json is not a webspace-logic/1 file")
		return
	for p in d.problems:
		print("webspace: logic.json: ", p)
	use(d, base, origins)


## Draws `d` for the open space (its sounds from `base`, allowed origins
## `origins`). The manifest's logic file comes through here; tests and the
## screen catalog give one directly.
func use(d: LogicDef, base := "", origins: Array = []) -> void:
	def = d
	scene.set_def(d)
	if base != "":
		sounds.load_all(d.sounds, base, origins)
	changed.emit()


func _on_room_state(state: String, _message: String) -> void:
	if state != "joined" and live:
		live = false  # the next join brings a full state
		changed.emit()
	elif def:
		changed.emit()


func _resolve(url: String) -> String:
	var base := String(runtime.current_manifest.get("url", "")) if runtime else ""
	if url == "" or base == "" or not ClassDB.class_exists("WebspaceUrl"):
		return ""
	var r: Dictionary = ClassDB.class_call_static("WebspaceUrl", "resolve", base, url)
	return r.url if r.get("ok", false) else ""


func _log(line: String) -> void:
	events.append("%s %s" % [Time.get_time_string_from_system(), line.left(120)])
	if events.size() > MAX_EVENTS:
		events = events.slice(events.size() - MAX_EVENTS)
