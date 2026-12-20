class_name SpaceNpcs
extends Node
## The space's NPCs in the app (v0.3 M17-B): an NpcAvatar for each NPC of
## logic.json, placed every frame from what the room said (LogicNpc: where
## it stood, its route, speed and start time) on the room clock, so every
## visitor sees it in the same place without a message per step.
##
## - Before the room speaks (or without one) NPCs stand where logic.json
##   puts them.
## - Gestures play for GESTURE_S (a sit holds until it walks); a line
##   shows in its bubble and goes out as `said` for the chat, once.
## - Models of the space (a person's .vrm/.glb, a creature's .glb) come
##   through the asset cache, built once per file however many NPCs wear
##   it; a dialogue pane's portrait is captured from them once (portrait()).
##
## SpaceLogic owns it and asks it for NPCs to interact with.

## An NPC said `text` (a new line, not one from before you came).
signal said(npc: String, title: String, text: String)
## portrait(npc) has a picture now.
signal portrait_ready(npc: String)

## Gestures but sit play this long.
const GESTURE_S := 2.5
## A line said longer ago than this is not shown when you arrive.
const SAY_FRESH_S := SpeechBubble.SECONDS
## Visitors this near get looked at.
const LOOK_M := 4.0
const LOOK_EVERY := 0.2
const EYE_HEIGHT := 1.55
## Interact prompts aim at the chest.
const CHEST_HEIGHT := 1.1
const MODEL_MAX_BYTES := 8 * 1024 * 1024
const MODEL_PRIORITY := 15
const PORTRAIT_PX := 160

var def: LogicDef
## The space's root node: NPCs stand in its space, like logic.json's points.
var root: Node3D
## func() -> float: seconds on the room clock.
var clock: Callable = func() -> float: return Time.get_unix_time_from_system()
## func() -> PackedVector3Array: where visitors stand (world), you included.
var people: Callable = func() -> PackedVector3Array: return PackedVector3Array()
## SpaceRuntime.fetch_asset / release_asset, and url -> absolute url.
var fetch: Callable
var release: Callable
var resolve: Callable = func(url: String) -> String: return url
var origins: Array = []
## name -> the room's last word (RoomConnection's npcs entry).
var states := {}
## name -> NpcAvatar
var avatars := {}

var _gesture := {}  # name -> the gesture playing ("" none)
var _said := {}  # name -> say_start_ms already shown
var _worn := {}  # name -> the model reference it wears
var _scenes := {}  # url -> PackedScene (null: it failed)
var _waiting := {}  # url -> AvatarLibrary.Waiter
var _portraits := {}  # name -> Texture2D
var _capturing := {}
var _gen := 0
var _look_wait := 0.0


func _init() -> void:
	name = "Npcs"


## Shows `d`'s NPCs under `root` (where logic.json puts them until the room
## says otherwise).
func set_def(d: LogicDef) -> void:
	_free_avatars()
	def = d
	if d == null or root == null or not is_instance_valid(root):
		return
	for n: String in d.npcs:
		var e: Dictionary = d.npcs[n]
		var a := NpcAvatar.new()
		a.look_at_players = e.look_at_players
		a.setup_npc(n, e.title, e.avatar, String(e.get("prompt", "")))
		a.set_shown(e.visible)
		root.add_child(a)
		a.pose(e.at, e.yaw, false, 0.0, 1.0)
		avatars[n] = a
		if e.model == "" and (e.avatar == "" or e.avatar.begins_with("builtin:")):
			_worn[n] = e.avatar  # setup_npc put it on
		_wear(n)


## The room's state of `npc` (a "logic" event's npcs entry).
func apply(npc: String, st: Dictionary) -> void:
	if def == null or not def.npcs.has(npc):
		return
	states[npc] = st
	var a: NpcAvatar = avatars.get(npc)
	if a == null:
		return
	a.set_shown(bool(st.get("visible", true)))
	_wear(npc)
	var say := String(st.get("say", ""))
	var at := int(st.get("say_start_ms", 0))
	if say != "" and _said.get(npc, -1) != at:
		_said[npc] = at
		if clock.call() - at / 1000.0 < SAY_FRESH_S:
			a.say(say)
			said.emit(npc, String(def.npcs[npc].title), say)


## A full state is coming: NPCs go back to logic.json's start until it does.
func reset() -> void:
	states.clear()
	if def:
		for n: String in avatars:
			(avatars[n] as NpcAvatar).set_shown(def.npcs[n].visible)


## True while an NPC's model is still being fetched or read.
func loading() -> bool:
	return not _waiting.is_empty()


func clear() -> void:
	_gen += 1
	_free_avatars()
	def = null
	_scenes.clear()
	_waiting.clear()
	_portraits.clear()
	_capturing.clear()


## Where `npc` stands and faces now: {position (in root's space), yaw, walking, speed}.
func place(npc: String, now: float) -> Dictionary:
	var e: Dictionary = def.npcs[npc]
	var st: Dictionary = states.get(npc, {})
	if st.is_empty():
		return {position = e.at, yaw = e.yaw, walking = false, speed = 0.0}
	var speed := float(st.get("speed", e.speed))
	var t := now - int(st.get("route_start_ms", 0)) / 1000.0
	var p := NpcRoute.at(st.get("position", e.at), float(st.get("yaw", 0.0)), st.get("route", PackedVector3Array()),
		speed, t)
	p.speed = speed
	return p


## NPCs you can talk to within reach of `at` (world): [[distance, name]...].
func in_reach(at: Vector3) -> Array:
	var out := []
	for n: String in avatars:
		var a: NpcAvatar = avatars[n]
		var e: Dictionary = def.npcs[n]
		if e.prompt == "" or not a.shown or not a.is_inside_tree():
			continue
		var d := at.distance_to(a.global_position)
		if d <= e.range:
			out.append([d, n])
	return out


func can_talk(npc: String) -> bool:
	return def != null and def.npcs.has(npc) and def.npcs[npc].prompt != ""


func position_of(npc: String) -> Vector3:
	var a: NpcAvatar = avatars.get(npc)
	return a.global_position + Vector3.UP * CHEST_HEIGHT if a and a.is_inside_tree() else Vector3.ZERO


## What a tap on `npc` may land on.
func nodes_of(npc: String) -> Array[Node3D]:
	var a: NpcAvatar = avatars.get(npc)
	var out: Array[Node3D] = []
	if a and a.visual:
		out.append(a.visual)
	return out


## The name over its head.
func title(npc: String) -> String:
	return String(def.npcs[npc].title) if def and def.npcs.has(npc) else ""


## A head-and-shoulders picture of `npc` for its dialogue panes: a built-in
## avatar's portrait, else a capture of its model (portrait_ready when it
## comes). Null until then, or headless.
func portrait(npc: String) -> Texture2D:
	if def == null or not def.npcs.has(npc):
		return null
	if _portraits.has(npc):
		return _portraits[npc]
	var ref := _ref(npc)
	if ref == "" or ref.begins_with("builtin:"):
		var pick := RemoteAvatar.stand_in_for(ref, "") if ref != "" else AvatarCatalog.DEFAULT
		return AvatarCatalog.portrait(pick)
	if not _capturing.has(npc):
		_capturing[npc] = true
		_capture(npc, ref)
	return null


func _process(delta: float) -> void:
	if def == null or avatars.is_empty():
		return
	var now: float = clock.call()
	for n: String in avatars:
		var a: NpcAvatar = avatars[n]
		if not is_instance_valid(a) or not a.visible:
			continue
		var p := place(n, now)
		a.pose(p.position, p.yaw, p.walking, p.speed, delta)
		_play_gesture(n, a, p.walking, now)
	_look_wait -= delta
	if _look_wait <= 0.0:
		_look_wait = LOOK_EVERY
		_look_around()


func _play_gesture(n: String, a: NpcAvatar, walking: bool, now: float) -> void:
	var st: Dictionary = states.get(n, {})
	var g := String(st.get("gesture", ""))
	var since := now - int(st.get("gesture_start_ms", 0)) / 1000.0
	var holds := since < GESTURE_S
	if g == "sit":  # sits until it walks off
		holds = int(st.get("gesture_start_ms", 0)) >= int(st.get("route_start_ms", 0))
	var want := g if g != "" and holds and not walking else ""
	if _gesture.get(n, "") != want:
		_gesture[n] = want
		a.gesture(want)


func _look_around() -> void:
	var seen: PackedVector3Array = people.call()
	for n: String in avatars:
		var a: NpcAvatar = avatars[n]
		if not a.look_at_players or not a.visible:
			continue
		var best: Variant = null
		var best_d := LOOK_M
		for p in seen:
			var d := p.distance_to(a.global_position)
			if d < best_d and d > 0.3:
				best_d = d
				best = p + Vector3.UP * EYE_HEIGHT
		a.look_at_point(best)


## The model `npc` wears: the room's npc_avatar, else logic.json's avatar or model.
func _ref(npc: String) -> String:
	var e: Dictionary = def.npcs[npc]
	if e.model != "":
		return e.model
	var room_pick := String(states.get(npc, {}).get("avatar", ""))
	return room_pick if room_pick != "" else e.avatar


func _wear(npc: String) -> void:
	var ref := _ref(npc)
	if _worn.get(npc, null) == ref:
		return
	_worn[npc] = ref
	_portraits.erase(npc)
	var a: NpcAvatar = avatars[npc]
	if ref == "" or ref.begins_with("builtin:"):
		a.wear_builtin(ref)
		return
	var creature: bool = def.npcs[npc].model != ""
	var scene: PackedScene = await _scene_for(ref, creature)
	if is_instance_valid(a) and _worn.get(npc) == ref and scene:
		a.wear(scene, creature)


## The built model of `ref` (a file of the space), once per file.
func _scene_for(ref: String, creature: bool) -> PackedScene:
	var url: String = resolve.call(ref)
	if url == "" or not fetch.is_valid():
		return null
	if _scenes.has(url):
		return _scenes[url]
	if _waiting.has(url):
		return await (_waiting[url] as AvatarLibrary.Waiter).done
	var w := AvatarLibrary.Waiter.new()
	_waiting[url] = w
	var gen := _gen
	var got: Dictionary = await fetch.call(url, "", 0, MODEL_PRIORITY, origins, MODEL_MAX_BYTES)
	var scene: PackedScene
	if got.get("ok", false) and gen == _gen:
		if creature:
			scene = await _load_creature(String(got.path))
		else:
			scene = await AvatarLibrary.load_scene(String(got.pin), {}, String(got.path))
	if got.get("ok", false) and release.is_valid():
		release.call(got.pin)
	if gen == _gen:
		_waiting.erase(url)
		_scenes[url] = scene
		if scene == null:
			print("webspace: npc model %s: %s" % [ref, got.get("message", "not a model")])
	w.done.emit(scene)
	return scene


static func _load_creature(path: String) -> PackedScene:
	var r := await SpaceLoader.new().load_glb(path)
	if not r.ok():
		return null
	var scene := PackedScene.new()
	var ok := scene.pack(r.root) == OK
	r.root.free()
	return scene if ok else null


func _capture(npc: String, ref: String) -> void:
	var gen := _gen
	var scene: PackedScene = await _scene_for(ref, def.npcs[npc].model != "")
	if scene == null or gen != _gen:
		return
	var preview := ModelPreview.new()
	preview.visible = false
	preview.turning = false
	add_child(preview)
	preview.show_node(scene.instantiate())
	var img: Image = await preview.capture_portrait(PORTRAIT_PX)
	preview.queue_free()
	if img == null or gen != _gen:
		return
	_portraits[npc] = ImageTexture.create_from_image(img)
	portrait_ready.emit(npc)


func _free_avatars() -> void:
	for a: NpcAvatar in avatars.values():
		if is_instance_valid(a):
			a.queue_free()
	avatars.clear()
	states.clear()
	_gesture.clear()
	_said.clear()
	_worn.clear()
