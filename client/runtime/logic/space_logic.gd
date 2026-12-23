class_name SpaceLogic
extends Node
## Space logic in the app: reads the space's public logic.json, draws the state
## the room sends (PresenceSync.logic_received) and sends what the visitor
## presses. The rules run on the server; this node only changes the scene
## (LogicScene), plays sounds (LogicSounds) and passes the room's notices on as
## signals for the HUD:
##
##     toast_requested(text)        a short notice (Snackbar, labelled with the space)
##     chat_requested(text)         a chat line from the space
##     portal_offered(url, title)   a portal on the portal card (the visitor taps to go)
##     confetti_requested           a `confetti` sound played: AppLogic bursts it
##
## Without a room that speaks logic (offline, an old server, a local file)
## things stay as logic.json starts them and status() says why, so the HUD
## can show "Interactive parts need a connection" instead of a dead button.

signal changed
signal toast_requested(text: String)
signal chat_requested(text: String)
signal portal_offered(url: String, title: String)
## A sound with `confetti` played for this visitor.
signal confetti_requested
## The visitor pressed an interactable (shown at once, before the room answers).
signal pressed(name: String)
## Panes' visibility or data changed (names of the panes, public or personal).
signal panes_changed(names: PackedStringArray)
## A portal of logic.json opened or closed: `node` is its scene node
## (SpacePortals dims it and stops it taking anyone through).
signal portal_changed(node: String, active: bool)
## An NPC said a line: its bubble shows it; the chat may too.
signal npc_said(title: String, text: String)

enum Status { NONE, OFFLINE, OFF, ON, PAUSED }

const MAX_EVENTS := 50
const LOGIC_PRIORITY := -5

var runtime: SpaceRuntime
var presence: PresenceSync
var scene: LogicScene
var sounds: LogicSounds
## The space's NPCs, drawn from the room's routes.
var npcs: SpaceNpcs
## The space's prop sets; their items are "set#index" targets.
var sets: SpaceSets
## The space's build canvases; "canvas:<name>" targets.
var canvases: SpaceCanvases
var def: LogicDef
## The room's last word (the debug menu's Logic page).
var vars := {}
var players := {}  # user id -> {name: value}
var machines := {}
var timers := {}
## Portals by logic.json name -> open (the room's word, else logic.json's).
var portals := {}
## Pane states from the room: name -> {visible: bool, data: Dictionary}.
## `personal` holds the panes shown to this visitor alone (a sheet).
var panes := {}
var personal := {}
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
	npcs = SpaceNpcs.new()
	add_child(npcs)
	npcs.said.connect(func(_npc: String, title: String, text: String) -> void:
		_log("say %s %s" % [title, text])
		npc_said.emit(title, text))
	sets = SpaceSets.new()
	add_child(sets)
	canvases = SpaceCanvases.new()
	add_child(canvases)


func attach(rt: SpaceRuntime, p: PresenceSync, space_lights: SpaceLights) -> void:
	runtime = rt
	presence = p
	scene.lights = space_lights
	scene.clock = p.now_unix
	sounds.fetch = rt.fetch_asset
	sounds.release = rt.release_asset
	npcs.clock = p.now_unix
	npcs.people = p.people.positions
	p.people.teams.attach(self)
	npcs.fetch = rt.fetch_asset
	npcs.release = rt.release_asset
	npcs.resolve = _resolve
	sets.fetch = rt.fetch_asset
	sets.release = rt.release_asset
	sets.resolve = _resolve
	canvases.fetch = rt.fetch_asset
	canvases.release = rt.release_asset
	canvases.resolve = _resolve
	canvases.presence = p
	canvases.blocked_ids = p.people.blocked_key_ids
	p.people.blocks.changed.connect(canvases.refresh_hidden)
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
	panes.clear()
	personal.clear()
	portals.clear()
	events.clear()
	scene.clear()
	sounds.clear()
	npcs.clear()
	sets.clear()
	canvases.clear()
	if scene.lights:
		scene.lights.clear_overrides()
	changed.emit()


## The interactables (NPCs to talk to, set items to press) within reach
## of `at` (world position), nearest first.
func in_reach(at: Vector3) -> PackedStringArray:
	var found: Array = []
	if def:
		for name: String in def.interactables:
			var it: Dictionary = def.interactables[name]
			var d := at.distance_to(scene.to_world(it.at))
			if d <= it.range:
				found.append([d, name])
		found.append_array(npcs.in_reach(at))
		found.append_array(sets.in_reach(at))
		found.append_array(canvases.in_reach(at))
	found.sort()
	var out := PackedStringArray()
	for f: Array in found:
		out.append(f[1])
	return out


## An interactable's prompt ("Press"), or a default.
func prompt(name: String) -> String:
	var p := ""
	if def and def.interactables.has(name):
		p = def.interactables[name].prompt
	elif npcs.can_talk(name):
		p = def.npcs[name].prompt
	elif canvases.can_press(name):
		p = canvases.prompt(name)
	else:
		p = sets.prompt(name)
	return p if p != "" else "Interact"


## Where an interactable (or an NPC) is, in the world.
func position_of(name: String) -> Vector3:
	if def and def.interactables.has(name):
		return scene.to_world(def.interactables[name].at)
	if sets.can_press(name):
		return sets.position_of(name)
	if canvases.can_press(name):
		return canvases.position_of(name)
	return npcs.position_of(name)


## The nodes a visitor can tap for `name` (its `nodes`, an NPC's model).
func nodes_of(name: String) -> Array[Node3D]:
	if def == null:
		return []
	if def.interactables.has(name):
		return scene.nodes_named(def.interactables[name].nodes)
	return npcs.nodes_of(name)


## World boxes a tap on `name` may land in, besides its nodes (a set item's model).
func boxes_of(name: String) -> Array[AABB]:
	var out: Array[AABB] = []
	var box := sets.box_of(name) if def else AABB()
	if box.has_volume():
		out.append(box)
	return out


## An NPC's name over its head (dialogue panes), "" for none.
func npc_title(npc: String) -> String:
	return npcs.title(npc)


## An NPC's portrait for its dialogue panes, or null until it is captured.
func npc_portrait(npc: String) -> Texture2D:
	return npcs.portrait(npc)


## Presses an interactable or talks to an NPC: the room decides what
## happens. False when the room can't hear it (status_note() says why).
func interact(name: String) -> bool:
	if def and canvases.can_press(name):
		return canvases.press(name)  # the build view; builds go through canvases.build
	if def == null or not (def.interactables.has(name) or npcs.can_talk(name) or sets.can_press(name)):
		return false
	pressed.emit(name)
	if def.interactables.has(name):
		scene.pulse(nodes_of(name))
	if status() != Status.ON or presence.room == null:
		return false
	_log("press %s" % name)
	var item := SpaceSets.split(name)
	if item[1] >= 0 and def.sets.has(item[0]):
		return presence.room.send_logic_input("interact", item[0], "", "", item[1])
	return presence.room.send_logic_input("interact", name)


## A "logic" or "logic_effect" event of RoomConnection.poll().
func handle(e: Dictionary) -> void:
	if e.get("type") == "logic_effect":
		_effect(e)
		return
	if e.get("type") == "canvas_edits":
		canvases.apply_edits(e)
		return
	if e.get("type") != "logic":
		return
	var was := status()
	live = true
	paused = bool(e.get("paused", false))
	var touched := PackedStringArray()
	if e.get("full", false):
		vars.clear()
		players.clear()
		machines.clear()
		timers.clear()
		touched = _pane_names()
		panes.clear()
		personal.clear()
		scene.reset()
		npcs.reset()
		sets.reset()
		canvases.reset()
		_reset_portals()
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
	var npc_states: Dictionary = e.get("npcs", {})
	for name: String in npc_states:
		npcs.apply(name, npc_states[name])
	var set_states: Dictionary = e.get("sets", {})
	for name: String in set_states:
		sets.apply(name, set_states[name])
	var canvas_states: Dictionary = e.get("canvases", {})
	for name: String in canvas_states:
		canvases.apply(name, canvas_states[name])
	var ps_open: Dictionary = e.get("portals", {})
	for name: String in ps_open:
		_set_portal(name, bool(ps_open[name]))
	for key: String in ["panes", "personal"]:
		var store: Dictionary = panes if key == "panes" else personal
		var got: Dictionary = e.get(key, {})
		for name: String in got:
			var st: Dictionary = got[name]
			store[name] = {visible = bool(st.get("visible", false)), data = st.get("data", {})}
			if not touched.has(name):
				touched.append(name)
	if not touched.is_empty() or not e.get("vars", {}).is_empty() or not ps.is_empty() \
			or not e.get("machines", {}).is_empty() or not e.get("timers", {}).is_empty():
		# Documents bind to vars, players and states too: every pane looks.
		panes_changed.emit(touched)
	if was != status() or e.get("full", false):
		changed.emit()


## A pane's state as it shows here: {visible, data, personal}. Before the
## room speaks (or without one) it is logic.json's start: shown when the
## pane says `visible`, with no data.
func pane_state(name: String) -> Dictionary:
	if live:
		var mine: Dictionary = personal.get(name, {})
		if mine.get("visible", false):
			return {visible = true, data = mine.get("data", {}), personal = true}
		var pub: Dictionary = panes.get(name, {})
		return {visible = pub.get("visible", false), data = pub.get("data", {}), personal = false}
	var start: bool = def != null and def.panes.has(name) and def.panes[name].visible
	return {visible = start, data = {}, personal = false}


## The panes shown to this visitor alone, now.
func personal_panes() -> PackedStringArray:
	var out := PackedStringArray()
	if live:
		for name: String in personal:
			if personal[name].get("visible", false):
				out.append(name)
	return out


## The room's clock in unix milliseconds (this device's outside a room):
## timers count down to a time on it.
func now_ms() -> int:
	return int((presence.now_unix() if presence else Time.get_unix_time_from_system()) * 1000.0)


## This visitor's own player variables (a document's `me.`).
func my_vars() -> Dictionary:
	var id: int = presence.your_id if presence else 0
	return players.get(id, {})


## Presses a pane's button: the room decides what happens. False when the
## room can't hear it (status_note() says why). `value` is cut to 64 bytes.
func press_pane(pane: String, button: String, value := "") -> bool:
	if def == null or not def.panes.has(pane) or not LogicDef.is_name(button):
		return false
	if status() != Status.ON or presence.room == null:
		return false
	var v := value
	while v.to_utf8_buffer().size() > Contract.MAX_PANE_VALUE:
		v = v.left(v.length() - 1)
	_log("pane %s %s %s" % [pane, button, v])
	return presence.room.send_logic_input("pane_button", pane, button, v)


func _pane_names() -> PackedStringArray:
	var out := PackedStringArray()
	for name: String in panes:
		out.append(name)
	for name: String in personal:
		if not out.has(name):
			out.append(name)
	return out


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
			var sound := String(e.get("name", ""))
			sounds.play(sound)
			if def and (def.sounds.get(sound, {}) as Dictionary).get("confetti", false):
				confetti_requested.emit()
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
	npcs.root = root
	npcs.origins = m.get("allowed_origins", [])
	sets.root = root
	sets.origins = npcs.origins
	canvases.root = root
	canvases.origins = npcs.origins
	var logic_url := String(m.get("logic", ""))
	if logic_url == "":
		return
	var gen := _gen
	var origins: Array = m.get("allowed_origins", [])
	var r: Dictionary = await runtime.fetch_asset(logic_url, "", 0, LOGIC_PRIORITY, origins, Contract.MAX_LOGIC_FILE_BYTES)
	if gen != _gen:
		runtime.release_asset(r.get("pin", ""))
		return
	if not r.ok:
		print("webspace: logic.json: %s" % r.message)
		return
	WorkerThreadPool.add_task(_parse.bind(gen, String(r.path), String(r.pin), String(m.get("url", "")), origins))


## The room's full state: portals start as logic.json says until it says
## otherwise.
func _reset_portals() -> void:
	portals.clear()
	_show_portals()


## Tells SpacePortals each portal's state: the room's word, else logic.json's.
func _show_portals() -> void:
	if def == null:
		return
	for name: String in def.portals:
		portal_changed.emit(String(def.portals[name].node), bool(portals.get(name, def.portals[name].active)))


func _set_portal(name: String, active: bool) -> void:
	portals[name] = active  # kept even before logic.json is in: use() applies it
	if def and def.portals.has(name):
		portal_changed.emit(String(def.portals[name].node), active)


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
	npcs.set_def(d)
	sets.set_def(d)
	canvases.set_def(d)
	_show_portals()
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
