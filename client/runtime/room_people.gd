class_name RoomPeople
extends Node
## Who is in the room: their names, roles and bodies
## (RemoteAvatar), who you muted or blocked, and the shared avatars they wear.
## PresenceSync owns the connection and tells this what the room said.
##
## Shared avatars are fetched and built when the "Show custom avatars" setting
## allows; only the MAX_CUSTOM nearest within CUSTOM_RANGE_M wear theirs,
## everyone else a built-in stand-in.

## Someone joined or left, or a name, role or block changed; users() has
## the list.
signal changed

## Role ranks: a role may moderate lower ones (can_moderate).
const _RANK := {"": 0, "moderator": 1, "owner": 2}
## How far away a tap can pick a person (person_at), metres.
const PICK_RANGE := 25.0
## Shared avatars shown at once, and how near (metres) they must be.
const MAX_CUSTOM := 12
const CUSTOM_RANGE_M := 25.0
## Someone wearing theirs keeps it this much further (no flicker at the edge).
const CUSTOM_HYSTERESIS_M := 2.0
## A built shared avatar is let go past this (memory); the cache keeps the file.
const CUSTOM_KEEP_M := 40.0
const CUSTOM_CHECK_S := 0.5
## Settings > You > Show custom avatars.
const SHOW_EVERYONE := "everyone"
const SHOW_CHATTED := "chatted"
const SHOW_NOBODY := "nobody"

## The RoomConnection while in a room (PresenceSync sets it).
var room: RefCounted
## Your avatar (PresenceSync.track) and your id in the room.
var you: AvatarController
var your_id := 0
## SHOW_EVERYONE, SHOW_CHATTED or SHOW_NOBODY.
var show_custom := SHOW_EVERYONE:
	set(v):
		show_custom = v
		_custom_check = 0.0  # apply at the next frame
## Builds others' shared avatars.
var shared := SharedAvatars.new()
## Keys of people whose chat you saw while in a room with them (this run):
## SHOW_CHATTED shows their avatars.
var chatted: Dictionary = {}
## Who is on which team, in a space with a team game.
var teams := PeopleTeams.new()
## Distances for shared avatars are measured from here; null = the camera.
var custom_viewer: Node3D
## Muted user keys (public keys, stable per origin): their chat is hidden.
var muted: Dictionary = {}
## People you blocked, by server: avatar and chat hidden.
var blocks := BlockList.new()
## The room server's people calls (roles, reports, moderation).
var api: PeopleApi
## Roles on this server, from its /api/roles at join: key -> "owner" |
## "moderator" (wsd.toml [roles]).
var roles: Dictionary = {}

var _users: Dictionary = {}  # id -> {id, name, avatar_url, key}
var _shown: Dictionary = {}  # id -> name as shown (shown_name)
var _remotes: Dictionary = {}  # id -> RemoteAvatar
var _seen: Dictionary = {}  # scratch for pose()
var _custom_check := 0.0
var _custom_loading: Dictionary = {}  # remote id -> true


func _ready() -> void:
	if api == null:
		api = PeopleApi.new()
		api.name = "PeopleApi"
		add_child(api)
	api.token = func() -> String: return String(room.get_session_token()) if room and room.has_method(&"get_session_token") else ""
	blocks.changed.connect(_on_blocks_changed)
	teams.changed.connect(_show_teams)


# --- what the room said --------------------------------------------------

## You are in: `id` is you, `users` ([{id, name, avatar_url, key}]) everyone.
func welcome(id: int, users_here: Array) -> void:
	your_id = id
	_users.clear()
	for u: Dictionary in users_here:
		_users[u.id] = u
	_changed()


func joined(u: Dictionary) -> void:
	if u.is_empty():
		return
	_users[u.id] = u
	# Seen in a snapshot before the Join: give them their own name and
	# avatar (the next sample spawns them again).
	_remove(u.id)
	_changed()


func left(id: int) -> void:
	_users.erase(id)
	_remove(id)
	_changed()


## Everyone goes (you left the room).
func clear() -> void:
	for id: int in _remotes.keys():
		_remove(id)
	_users.clear()
	roles = {}
	your_id = 0


## `id` said `text`: their bubble shows it. False when you don't hear them
## (muted or blocked).
func said(id: int, text: String) -> bool:
	if is_muted(id) or is_blocked(id):
		return false
	if user_key(id) != "":
		chatted[user_key(id)] = true
	var r := remote(id)
	if r:
		r.say(text)
	return true


func emoted(id: int, emote: int) -> void:
	var r := remote(id)
	if r and r.animator:
		r.animator.play_gesture(RemoteAvatar.GESTURE_OF_EMOTE.get(emote, &"wave"))


## Asks the server who has a role here (at each join).
func fetch_roles() -> void:
	var asked := room
	var got: Dictionary = await api.roles()
	if room and room == asked:
		roles = got
		_changed()


## Each frame in a room: puts everyone where the room's samples say.
func pose(delta: float) -> void:
	_seen.clear()
	for s: Dictionary in room.sample():
		var id: int = s.id
		# Buffered snapshots trail by the interpolation delay, so someone who
		# just left can still be sampled: only people in the room get a body.
		if id == your_id or not _users.has(id):
			continue
		_seen[id] = true
		var r := remote(id)
		if r == null:
			r = _spawn(id)
		r.visible = not is_blocked(id)
		r.apply(s)
	for id: int in _remotes:
		if not _seen.has(id):
			_remotes[id].visible = false  # out of view for now; left() frees it
	_custom_check -= delta
	if _custom_check <= 0.0:
		_custom_check = CUSTOM_CHECK_S
		update_custom_avatars()


## Works out shown names and gives name tags theirs; then tells listeners.
func _changed() -> void:
	_shown = PersonNames.shown(_users.values())
	for id: int in _remotes:
		remote(id).set_display_name(shown_name(id))
		remote(id).set_role(role_of(id))
	changed.emit()


## Everyone's tag and ring show their team; you have the ring alone.
func _show_teams() -> void:
	for id: int in _remotes:
		remote(id).set_team(teams.of.get(id, {}))
		teams.ring(id, remote(id))
	if is_instance_valid(you):
		teams.ring(your_id, you)


# --- who is here -----------------------------------------------------------

## Everyone in the room, you included: [{id, name, avatar_url, key}].
func users() -> Array:
	return _users.values()


## The person's identity key (hex), "" if unknown: stable across names.
func user_key(id: int) -> String:
	return _users.get(id, {}).get("key", "")


func user_name(id: int) -> String:
	return _users.get(id, {}).get("name", "#%d" % id)


## The name to show for someone: theirs, tagged when another person here uses
## it too (PersonNames).
func shown_name(id: int) -> String:
	return _shown.get(id, user_name(id))


func remote(id: int) -> RemoteAvatar:
	return _remotes.get(id)


## The person whose avatar or name tag is under `at` (screen pixels) as
## `camera` sees it, within `radius` pixels and PICK_RANGE metres: the
## nearest; 0 for none. A tap on someone opens their person card.
func person_at(at: Vector2, camera: Camera3D, radius: float) -> int:
	if camera == null:
		return 0
	var best := 0
	var best_d := INF
	for id: int in _remotes:
		var r: RemoteAvatar = _remotes[id]
		if not r.visible or not r.is_inside_tree():
			continue
		var base := r.global_position
		if camera.global_position.distance_to(base) > PICK_RANGE:
			continue
		# Feet to name tag: the nearest point of that line on screen.
		for h: float in [0.5, 1.0, 1.5, RemoteAvatar.TAG_HEIGHT]:
			var p := base + Vector3.UP * h
			if camera.is_position_behind(p):
				continue
			var d := camera.unproject_position(p).distance_to(at)
			if d < radius and d < best_d:
				best_d = d
				best = id
	return best


## Someone in view is moving (keeps the frame rate up, QualityManager).
func anyone_moving() -> bool:
	for r: RemoteAvatar in _remotes.values():
		if r.visible and r.speed > 0.2:
			return true
	return false


## Where everyone in view stands (world), you first: NPCs look at them
## (SpaceNpcs).
func positions() -> PackedVector3Array:
	var out := PackedVector3Array()
	if is_instance_valid(you) and you.is_inside_tree():
		out.append(you.global_position)
	for r: RemoteAvatar in _remotes.values():
		if r.visible and r.is_inside_tree():
			out.append(r.global_position)
	return out


## How far person `id` stands from you, metres: 0 for you, INF when they
## are not in view (People lists the nearest first).
func distance_to(id: int) -> float:
	if id == your_id:
		return 0.0
	var r: RemoteAvatar = _remotes.get(id)
	if r == null or not r.visible or not r.is_inside_tree() or not is_instance_valid(you) or not you.is_inside_tree():
		return INF
	return you.global_position.distance_to(r.global_position)


# --- mute, block, roles ----------------------------------------------------

func mute(id: int, on := true) -> void:
	var key: String = _users.get(id, {}).get("key", "")
	if key == "":
		return
	if on:
		muted[key] = true
	else:
		muted.erase(key)


func is_muted(id: int) -> bool:
	return muted.has(_users.get(id, {}).get("key", ""))


## The room server's origin ("https://host"), "" outside a room.
func origin() -> String:
	return api.origin if room else ""


## Blocks (or unblocks) `id` on this server, on this device: their avatar
## and chat stay hidden here until you unblock them in Settings > Identity.
func block(id: int, on := true) -> void:
	blocks.set_blocked(origin(), user_key(id), user_name(id), on)


func is_blocked(id: int) -> bool:
	return blocks.is_blocked(origin(), user_key(id))


## Key ids (as the room shows a canvas's owner) of everyone blocked on
## this server: {id: true}.
func blocked_key_ids() -> Dictionary:
	var out := {}
	if ClassDB.class_exists("WebspaceCanvas"):
		for key in blocks.keys_of(origin()):
			out[WebspaceCanvas.key_id(key)] = true
	return out


func _on_blocks_changed() -> void:
	for id: int in _remotes:
		if is_blocked(id):
			_remotes[id].visible = false
	_custom_check = 0.0
	changed.emit()


## "owner", "moderator" or "" (wsd.toml [roles] on this server).
func role_of(id: int) -> String:
	return roles.get(user_key(id), "")


## Whether you may mute or remove `id` here: your role outranks theirs.
func can_moderate(id: int) -> bool:
	return id != your_id and _RANK[role_of(your_id)] > _RANK[role_of(id)]


## A moderator action on `id` ("kick", "mute", "unmute"); PeopleApi's answer.
func moderate(id: int, action: String) -> Dictionary:
	return await api.moderate(action, user_key(id))


## Reports `id` to this server's host (with the room's last chat lines).
func report(id: int, reason: String, note: String) -> Dictionary:
	return await api.report(user_key(id), reason, note)


# --- bodies and shared avatars ---------------------------------------------

func _spawn(id: int) -> RemoteAvatar:
	var u: Dictionary = _users.get(id, {})
	var r := RemoteAvatar.new()
	r.setup(id, shown_name(id) if u.has("name") else "", u.get("avatar_url", ""), u.get("key", ""))
	r.set_role(role_of(id))
	r.set_team(teams.of.get(id, {}))
	add_child(r)
	teams.ring(id, r)
	_remotes[id] = r
	return r


func _remove(id: int) -> void:
	var r: RemoteAvatar = _remotes.get(id)
	if r:
		_remotes.erase(id)
		_custom_loading.erase(id)
		r.queue_free()


## Whether `id`'s shared avatar may show (the setting; muted and blocked
## people never).
func shows_custom(id: int) -> bool:
	if is_muted(id) or is_blocked(id):
		return false
	match show_custom:
		SHOW_EVERYONE:
			return true
		SHOW_CHATTED:
			return chatted.has(user_key(id))
	return false


## Puts shared avatars on the nearest people the setting allows:
## at most MAX_CUSTOM, within CUSTOM_RANGE_M; the rest wear their stand-in.
## Wanted ones are fetched and built; far ones are let go. Runs every
## CUSTOM_CHECK_S (tests call it directly).
func update_custom_avatars() -> void:
	var viewer := custom_viewer if custom_viewer else get_viewport().get_camera_3d() as Node3D
	var near: Array = []
	for r: RemoteAvatar in _remotes.values():
		if r.custom_id == "":
			continue
		var d := INF
		if viewer and r.visible and shows_custom(r.user_id):
			d = viewer.global_position.distance_to(r.global_position)
		near.append([d, r])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var base: String = room.get_avatars_url() if room else ""
	var wanted := 0
	for e: Array in near:
		var d: float = e[0]
		var r: RemoteAvatar = e[1]
		var reach := CUSTOM_RANGE_M + (CUSTOM_HYSTERESIS_M if r.wearing_custom else 0.0)
		var want := wanted < MAX_CUSTOM and d < reach
		if want:
			wanted += 1
			if r.custom_scene == null:
				_load_custom(r, base)
		r.wear_custom(want)
		if not want and d > CUSTOM_KEEP_M:
			r.custom_scene = null


func _load_custom(r: RemoteAvatar, base: String) -> void:
	if _custom_loading.has(r.user_id) or shared.failed(r.custom_id) or base == "":
		return
	_custom_loading[r.user_id] = true
	var id := r.user_id
	var scene := await shared.scene_for(r.custom_id, base)
	_custom_loading.erase(id)
	if is_instance_valid(r) and scene:
		r.custom_scene = scene
		_custom_check = 0.0  # wear it at the next frame if still wanted
