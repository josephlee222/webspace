class_name PresenceSync
extends Node
## Multiplayer presence for the open space (plan M4.8): joins the space's room
## when the manifest has a session API, sends the local avatar's pose, and
## shows everyone else as RemoteAvatars.
##
##   SpaceRuntime.loaded -> RoomConnection.start (worker thread: session,
##   WebSocket, snapshots) -> poll() events + sample() poses each frame
##
## Leaving a space (or opening another) stops the room. Only scene-tree work
## happens here; networking and decoding run on RoomConnection's thread.
##
## Shared avatars (v0.2 M9.9-M9.11): with custom_avatar set, the room
## connection uploads that file to the space's server at join and others
## see it. Others' shared avatars are fetched and built when the "Show
## custom avatars" setting allows; only the MAX_CUSTOM nearest within
## CUSTOM_RANGE_M wear theirs, everyone else a built-in stand-in.

## The room connection changed state: idle, authenticating, connecting,
## joining, joined, waiting (retrying), needs_password, stopped.
signal room_state_changed(state: String, message: String)
signal chat_received(id: int, user_name: String, text: String)
## Someone joined or left; users() has the list.
signal users_changed
## The room says this space is password protected: call submit_password().
signal password_needed(wrong: bool)
signal kicked(message: String)
## Something went wrong in the room while the space stays open (plan
## M6.16): one of PROBLEM_KINDS, for the error catalogue. "ok" when it is
## over (joined again).
signal problem(kind: String, message: String)
## Space logic from the room (protocol v3): a "logic" or "logic_effect"
## event of RoomConnection.poll(), for SpaceLogic. A "logic" event with full
## true replaces everything known (each join sends one).
signal logic_received(event: Dictionary)
## Something the room told you about yourself, for the chat as a note:
## "a moderator muted you in this room" (an Error the server sent).
signal notice(text: String)
## The room refused something this visitor sent (Error NotAllowed, other
## than a mute): a press from too far away says TOO_FAR_MESSAGE.
signal refused(message: String)
## The space was updated on the server (a new build published, protocol
## 5): the room sent everyone away to load it again.
signal space_updated
## The room just joined is in a space that saves data for you (the session
## answer's "saves", v0.3 M15.14): the app may suggest a backup.
signal space_saves

## Every kind `problem` can carry (ErrorCatalog has an entry for each).
## Seconds in the background before the room is left.
const PAUSE_GRACE_S := 10.0
const PROBLEM_KINDS := ["connection_lost", "needs_password", "kicked", "banned", "not_allowed", "replaced", "room_full",
	"app_too_old"]
## Kick reasons from proto/webspace.fbs (KickReason).
const KICK_KICKED := 1
const KICK_BANNED := 2
const KICK_ROOM_CLOSED := 3
const KICK_SERVER_SHUTDOWN := 4
## The space needs a newer app (logic.json min_app, v0.3 M18.6).
const KICK_PROTOCOL_MISMATCH := 5
const KICK_REPLACED := 7
const KICK_SPACE_UPDATED := 9
## Error codes from proto/webspace.fbs (ErrorCode): NotAllowed is a
## moderator's mute.
const ERROR_NOT_ALLOWED := 3
## The server's words for a moderator's mute (room.MutedMessage).
const MUTED_MESSAGE := "a moderator muted you in this room"
## The room's words for a logic press from out of range (server room/logic.go).
const TOO_FAR_MESSAGE := "too far away"
## Role ranks: a role may moderate lower ones (can_moderate).
const _RANK := {"": 0, "moderator": 1, "owner": 2}
## How far away a tap can pick a person (person_at), metres.
const PICK_RANGE := 25.0
## Rejoin delay after the server closed the room or restarted.
const REJOIN_AFTER_S := 3.0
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

var runtime: SpaceRuntime
var avatar: AvatarController
var identity: IdentityStore
var display_name := "Guest"
## "builtin:<name>" from AvatarCatalog: what others see when no custom
## avatar is shared. Change it (and custom_avatar) with set_avatar().
var avatar_url := "builtin:" + String(AvatarCatalog.DEFAULT)
## Your imported avatar's id (AvatarLibrary) to share, "" for none.
var custom_avatar := ""
## Settings > You > Show custom avatars: SHOW_EVERYONE, SHOW_CHATTED or SHOW_NOBODY.
var show_custom := SHOW_EVERYONE
## Builds others' shared avatars.
var shared := SharedAvatars.new()
## Keys of people whose chat you saw while in a room with them (this run):
## SHOW_CHATTED shows their avatars.
var chatted: Dictionary = {}
## Distances for shared avatars are measured from here; null = the camera.
var custom_viewer: Node3D
## Where remote avatars go; defaults to this node.
var remote_parent: Node
## Muted user keys (public keys, stable per origin): their chat is hidden.
var muted: Dictionary = {}
## People you blocked, by server (v0.3 M15.12): avatar and chat hidden.
var blocks := BlockList.new()
## The room server's people calls (roles, reports, moderation).
var api: PeopleApi
## Roles on this server, from its /api/roles at join: key -> "owner" |
## "moderator" (wsd.toml [roles]).
var roles: Dictionary = {}

var room: RefCounted  # RoomConnection
var your_id := 0
## The protocol version of the room's last Welcome: 3 and up speak space logic.
var room_protocol := 0
## The room joined: its space path ("/plaza") and instance (the debug
## menu's Logic page asks the server about it).
var room_space := ""
var room_instance := 0
## The session API's address (the room's server).
var room_session := ""
var state := "idle"

var _users: Dictionary = {}  # id -> {id, name, avatar_url, key}
var _shown: Dictionary = {}  # id -> name as shown (shown_name)
var _remotes: Dictionary = {}  # id -> RemoteAvatar
var _seen: Dictionary = {}  # scratch for sample()
var _password_sent := false
var _manifest: Dictionary = {}
var _problem := ""
var _rejoining := false
var _custom_check := 0.0
var _custom_loading: Dictionary = {}  # remote id -> true


## Settings > Identity > Separate identity for each server.
func bind_settings() -> void:
	Settings.on(UserSettings.SEPARATE_IDENTITY, func(v: Variant) -> void: identity.separate = bool(v))
	Settings.on(UserSettings.SHOW_CUSTOM_AVATARS, _set_show_custom)


func _set_show_custom(value: Variant) -> void:
	show_custom = String(value)
	_custom_check = 0.0  # apply at the next frame


func _ready() -> void:
	if remote_parent == null:
		remote_parent = self
	if api == null:
		api = PeopleApi.new()
		api.name = "PeopleApi"
		add_child(api)
	api.token = func() -> String: return String(room.get_session_token()) if room and room.has_method(&"get_session_token") else ""
	blocks.changed.connect(_on_blocks_changed)
	if identity == null:
		identity = IdentityStore.new()
	set_process(false)
	set_physics_process(false)


## Hooks the runtime and the local avatar. Safe to call once both exist.
func attach(rt: SpaceRuntime, local: AvatarController) -> void:
	runtime = rt
	shared.fetch = rt.fetch_asset
	shared.release = rt.release_asset
	runtime.loaded.connect(_on_space_loaded)
	runtime.resolved.connect(func(_u: String, _m: Dictionary) -> void: leave())
	runtime.closed.connect(leave)
	track(local)


## The local avatar whose pose is sent. Its teleports (spawn, portal,
## respawn) go out as the new pose and the teleport flag in one input, so the
## server never sees the jump without the flag and snaps the avatar back.
func track(local: AvatarController) -> void:
	avatar = local
	avatar.teleported.connect(func(xf: Transform3D) -> void:
		if room:
			var rot := avatar.visual.quaternion if avatar.visual else Quaternion.IDENTITY
			room.teleport_to(xf.origin, rot))


## Joins the room of the space whose manifest is `manifest` (needs
## manifest.realtime_session and manifest.url). Returns false when the space
## is single-player or the extension is missing.
func join(manifest: Dictionary) -> bool:
	leave()
	_manifest = manifest
	var session: String = manifest.get("realtime_session", "")
	var path := space_path(manifest.get("url", ""))
	if session == "" or path == "" or not ClassDB.class_exists("RoomConnection"):
		return false
	room = ClassDB.instantiate("RoomConnection")
	if custom_avatar != "" and AvatarLibrary.has(custom_avatar):
		room.set_avatar_file(ProjectSettings.globalize_path(AvatarLibrary.path_of(custom_avatar)), custom_avatar)
	if not room.start(session, path, identity.seed_for(session), display_name, avatar_url):
		room = null
		return false
	room_space = path
	room_session = session
	api.origin = IdentityStore.origin_of(session)
	set_process(true)
	set_physics_process(true)
	return true


## What others see: `url` ("builtin:<name>") and, to share an imported
## avatar instead, its id. A change while in a room joins it again, since
## the room learns avatars only at join.
func set_avatar(url: String, custom_id := "") -> void:
	if url == avatar_url and custom_id == custom_avatar:
		return
	avatar_url = url
	custom_avatar = custom_id
	if room:
		rejoin()


## What became of your shared avatar at the last join: {state: none |
## unsupported | shared | refused | failed, message}.
func avatar_share() -> Dictionary:
	return room.get_avatar_share() if room else {state = "none", message = ""}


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


## Puts shared avatars on the nearest people the setting allows (M9.11):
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


## Unix seconds on the room server's clock once joined (so everyone in a
## room shares the sky's hour), the device clock otherwise.
func now_unix() -> float:
	if room:
		var ms: int = room.get_server_time_ms()
		if ms > 0:
			return ms / 1000.0
	return Time.get_unix_time_from_system()


## Joins the same room again now (Retry now on the reconnect banner).
func rejoin() -> bool:
	if _manifest.is_empty():
		return false
	return join(_manifest)


func leave() -> void:
	_report("ok", "")
	if room:
		room.stop()
		room = null
	for id in _remotes.keys():
		_remove(id)
	_users.clear()
	roles = {}
	your_id = 0
	_password_sent = false
	set_process(false)
	set_physics_process(false)
	_set_state("idle", "")


## The app went to the background (AppLifecycle.paused): the room is left
## after PAUSE_GRACE_S unless the app comes back first (review B6), so
## others don't see a frozen avatar and the socket stops using battery.
func on_paused() -> void:
	if room and room.has_method(&"pause"):
		room.pause(int(PAUSE_GRACE_S * 1000.0))


## Back from the background: if the room was left meanwhile, join it again,
## with the reconnecting banner up until it is.
func on_resumed() -> void:
	if room == null or not room.has_method(&"resume"):
		return
	if room.resume() and rejoin():
		_report("connection_lost", "Reconnecting after the app was in the background")


func send_chat(text: String) -> void:
	text = text.strip_edges()
	if room and text != "":
		room.send_chat(text)


func submit_password(password: String) -> void:
	if room:
		_password_sent = true
		room.submit_password(password)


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


## Key ids (as the room shows a canvas's owner) of everyone blocked on
## this server: {id: true}.
func blocked_key_ids() -> Dictionary:
	var out := {}
	if ClassDB.class_exists("WebspaceCanvas"):
		for key in blocks.keys_of(origin()):
			out[WebspaceCanvas.key_id(key)] = true
	return out


func is_blocked(id: int) -> bool:
	return blocks.is_blocked(origin(), user_key(id))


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


func _fetch_roles() -> void:
	var session := room_session
	var got: Dictionary = await api.roles()
	if room and room_session == session:
		roles = got
		_users_changed()


func _on_blocks_changed() -> void:
	for id: int in _remotes:
		if is_blocked(id):
			_remotes[id].visible = false
	_custom_check = 0.0
	users_changed.emit()


## Someone in view is moving (keeps the frame rate up, QualityManager).
func anyone_moving() -> bool:
	for r: RemoteAvatar in _remotes.values():
		if r.visible and r.speed > 0.2:
			return true
	return false


## Where everyone in view stands (world), you first: NPCs look at them
## (SpaceNpcs, v0.3 M17.9).
func people_positions() -> PackedVector3Array:
	var out := PackedVector3Array()
	if is_instance_valid(avatar) and avatar.is_inside_tree():
		out.append(avatar.global_position)
	for r: RemoteAvatar in _remotes.values():
		if r.visible and r.is_inside_tree():
			out.append(r.global_position)
	return out


## How far person `id` stands from you, metres: 0 for you, INF when they
## are not in view (People lists the nearest first, v0.3.1).
func distance_to(id: int) -> float:
	if id == your_id:
		return 0.0
	var r: RemoteAvatar = _remotes.get(id)
	if r == null or not r.visible or not r.is_inside_tree() or not is_instance_valid(avatar) or not avatar.is_inside_tree():
		return INF
	return avatar.global_position.distance_to(r.global_position)


## Everyone in the room, you included: [{id, name, avatar_url, key}].
func users() -> Array:
	return _users.values()


## The person's identity key (hex), "" if unknown: stable across names.
func user_key(id: int) -> String:
	return _users.get(id, {}).get("key", "")


func user_name(id: int) -> String:
	return _users.get(id, {}).get("name", "#%d" % id)


## The name to show for someone: their name, with a short tag from their
## key when someone else here uses the same name, so nobody can pass as
## another person (review U3). People, chat and name tags all use it.
func shown_name(id: int) -> String:
	return _shown.get(id, user_name(id))


## Letters for key tags: no 0/o, 1/l/i or u, which read alike.
const TAG_ALPHABET := "23456789abcdefghjkmnpqrstvwxyz"
const TAG_CHARS := 5


## A person's short tag ("#k3f9q"), the same wherever they go: from the
## SHA-256 of their key, 5 characters of 30 (24 million tags).
static func key_tag(key: String) -> String:
	var h := key.sha256_buffer()
	var tag := "#"
	for i in TAG_CHARS:
		tag += TAG_ALPHABET[h[i] % TAG_ALPHABET.length()]
	return tag


## id -> name to show for `users` ([{id, name, key}]): a name that two of
## them use (in any case) gets each one's key tag.
static func shown_names(users: Array) -> Dictionary:
	var count := {}
	for u: Dictionary in users:
		var n := String(u.get("name", "")).strip_edges().to_lower()
		count[n] = int(count.get(n, 0)) + 1
	var shown := {}
	for u: Dictionary in users:
		var n := String(u.get("name", ""))
		if int(count.get(n.strip_edges().to_lower(), 0)) > 1:
			var key := String(u.get("key", ""))
			n += " " + (key_tag(key) if key != "" else "#%d" % int(u.id))
		shown[int(u.id)] = n
	return shown


## Works out shown names and gives remote name tags theirs; then tells
## listeners.
func _users_changed() -> void:
	_shown = shown_names(_users.values())
	for id: int in _remotes:
		(_remotes[id] as RemoteAvatar).set_display_name(shown_name(id))
		(_remotes[id] as RemoteAvatar).set_role(role_of(id))
	users_changed.emit()


func remote(id: int) -> RemoteAvatar:
	return _remotes.get(id)


## The room path for a manifest URL: "https://h/plaza/space.json" -> "/plaza".
static func space_path(manifest_url: String) -> String:
	if manifest_url == "" or not ClassDB.class_exists("WebspaceUrl"):
		return ""
	var u: Dictionary = ClassDB.class_call_static("WebspaceUrl", "parse", manifest_url)
	if not u.get("ok", false):
		return ""
	var path: String = u.path
	if path.ends_with("/space.json"):
		path = path.trim_suffix("/space.json")
	return path if path != "" else "/"


## Wire value of AvatarState.anim for the local avatar.
static func anim_code(local: AvatarController) -> int:
	if local.animator:
		var code: Variant = RemoteAvatar.GESTURE_OF_ANIM.find_key(local.animator.current_node())
		if code != null:
			return code
	return int(local.state)


func _exit_tree() -> void:
	if room:
		room.stop()  # joins the room thread
		room = null


func _on_space_loaded(url: String, manifest: Dictionary, _root: Node3D, _spawn: Transform3D, _info: SpaceInfo) -> void:
	if url == "":
		leave()  # a local file has no room
		return
	join(manifest)


func _physics_process(_delta: float) -> void:
	if room == null or avatar == null:
		return
	var rot := avatar.visual.quaternion if avatar.visual else Quaternion.IDENTITY
	var flags := RemoteAvatar.FLAG_ON_FLOOR if avatar.is_on_floor() else 0
	room.set_local_pose(avatar.global_position, avatar.velocity, rot, anim_code(avatar), flags)


func _process(delta: float) -> void:
	if room == null:
		return
	for e: Dictionary in room.poll():
		_handle(e)
	if room == null:  # an event may have ended the room
		return
	_seen.clear()
	for s: Dictionary in room.sample():
		var id: int = s.id
		# Buffered snapshots trail by the interpolation delay, so someone who
		# just left can still be sampled: only people in the room get a body.
		if id == your_id or not _users.has(id):
			continue
		_seen[id] = true
		var r: RemoteAvatar = _remotes.get(id)
		if r == null:
			r = _spawn(id)
		r.visible = not is_blocked(id)
		r.apply(s)
	for id in _remotes.keys():
		if not _seen.has(id):
			_remotes[id].visible = false  # out of view for now; Leave frees it
	_custom_check -= delta
	if _custom_check <= 0.0:
		_custom_check = CUSTOM_CHECK_S
		update_custom_avatars()


func _handle(e: Dictionary) -> void:
	match e.type:
		"state":
			_set_state(e.state, e.message)
			match String(e.state):
				"needs_password":
					password_needed.emit(_password_sent)
					_report("needs_password", "wrong" if _password_sent else "")
					_password_sent = false
				"waiting":
					_report("connection_lost", e.message)
				"joined":
					_report("ok", "")
					_fetch_roles()
					if room.has_method(&"get_space_saves") and room.get_space_saves():
						space_saves.emit()
				"stopped":
					# Refused at the session (ban, allowlist): unless a kick
					# already said why.
					if not _rejoining and _problem in ["", "connection_lost"] and e.message != "left the room":
						_report("not_allowed", e.message)
		"welcome":
			your_id = e.id
			room_protocol = int(e.get("protocol", 2))
			room_instance = int(e.get("instance", 0))
			_users.clear()
			for u: Dictionary in e.users:
				_users[u.id] = u
			_users_changed()
		"join":
			var u: Dictionary = e.user
			if not u.is_empty():
				_users[u.id] = u
				# Seen in a snapshot before the Join: give them their own
				# name and avatar (the next sample spawns them again).
				_remove(u.id)
				_users_changed()
		"leave":
			_users.erase(e.id)
			_remove(e.id)
			_users_changed()
		"chat":
			if is_muted(e.id) or is_blocked(e.id):
				return
			if user_key(e.id) != "":
				chatted[user_key(e.id)] = true
			var r: RemoteAvatar = _remotes.get(e.id)
			if r:
				r.say(e.text)
			chat_received.emit(e.id, shown_name(e.id), e.text)
		"emote":
			var r: RemoteAvatar = _remotes.get(e.id)
			if r and r.animator:
				r.animator.play_gesture(RemoteAvatar.GESTURE_OF_EMOTE.get(int(e.emote), &"wave"))
		"kicked":
			kicked.emit(e.message)
			match int(e.get("code", 0)):
				KICK_BANNED:
					_report("banned", e.message)
				KICK_REPLACED:
					_report("replaced", e.message)
				KICK_PROTOCOL_MISMATCH:
					_report("app_too_old", e.message)
				KICK_SPACE_UPDATED:
					space_updated.emit()  # the app opens the space again
				KICK_ROOM_CLOSED, KICK_SERVER_SHUTDOWN:
					# The space is still here: come back when the server is.
					_report("connection_lost", e.message)
					_rejoin_later()
				_:
					_report("kicked", e.message)
		"correction":
			if avatar:
				avatar.global_position = e.position
				avatar.velocity = e.velocity
				avatar.reset_physics_interpolation()
		"logic", "logic_effect", "canvas_edits":
			logic_received.emit(e)
		"error":
			if int(e.get("code", 0)) != ERROR_NOT_ALLOWED:
				push_warning("room: %s" % e.message)
			elif String(e.message) == MUTED_MESSAGE:
				notice.emit(tr("A moderator muted you in this room."))
			else:
				refused.emit(String(e.message))


func _spawn(id: int) -> RemoteAvatar:
	var u: Dictionary = _users.get(id, {})
	var r := RemoteAvatar.new()
	r.setup(id, shown_name(id) if u.has("name") else "", u.get("avatar_url", ""), u.get("key", ""))
	r.set_role(role_of(id))
	remote_parent.add_child(r)
	_remotes[id] = r
	return r


func _remove(id: int) -> void:
	var r: RemoteAvatar = _remotes.get(id)
	if r:
		_remotes.erase(id)
		_custom_loading.erase(id)
		r.queue_free()


func _report(kind: String, message: String) -> void:
	if kind == _problem and kind != "needs_password":
		return
	if kind == "ok" and _problem == "":
		return
	_problem = "" if kind == "ok" else kind
	problem.emit(kind, message)


func _rejoin_later() -> void:
	_rejoining = true
	var manifest := _manifest
	await get_tree().create_timer(REJOIN_AFTER_S).timeout
	_rejoining = false
	if _manifest == manifest and _problem == "connection_lost" and is_inside_tree():
		rejoin()


func _set_state(s: String, message: String) -> void:
	if s != state:
		state = s
		room_state_changed.emit(s, message)
