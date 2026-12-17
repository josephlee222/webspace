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

## Every kind `problem` can carry (ErrorCatalog has an entry for each).
## Seconds in the background before the room is left.
const PAUSE_GRACE_S := 10.0
const PROBLEM_KINDS := ["connection_lost", "needs_password", "kicked", "banned", "not_allowed", "replaced", "room_full"]
## Kick reasons from proto/webspace.fbs (KickReason).
const KICK_KICKED := 1
const KICK_BANNED := 2
const KICK_ROOM_CLOSED := 3
const KICK_SERVER_SHUTDOWN := 4
const KICK_REPLACED := 7
## Rejoin delay after the server closed the room or restarted.
const REJOIN_AFTER_S := 3.0

var runtime: SpaceRuntime
var avatar: AvatarController
var identity: IdentityStore
var display_name := "Guest"
## "builtin:<name>" from AvatarCatalog (custom avatar URLs come in M5).
var avatar_url := "builtin:" + String(AvatarCatalog.DEFAULT)
## Where remote avatars go; defaults to this node.
var remote_parent: Node
## Muted user keys (public keys, stable per origin): their chat is hidden.
var muted: Dictionary = {}

var room: RefCounted  # RoomConnection
var your_id := 0
var state := "idle"

var _users: Dictionary = {}  # id -> {id, name, avatar_url, key}
var _remotes: Dictionary = {}  # id -> RemoteAvatar
var _seen: Dictionary = {}  # scratch for sample()
var _password_sent := false
var _manifest: Dictionary = {}
var _problem := ""
var _rejoining := false


## Settings > Identity > Separate identity for each server.
func bind_settings() -> void:
	Settings.on(UserSettings.SEPARATE_IDENTITY, func(v: Variant) -> void: identity.separate = bool(v))


func _ready() -> void:
	if remote_parent == null:
		remote_parent = self
	if identity == null:
		identity = IdentityStore.new()
	set_process(false)
	set_physics_process(false)


## Hooks the runtime and the local avatar. Safe to call once both exist.
func attach(rt: SpaceRuntime, local: AvatarController) -> void:
	runtime = rt
	runtime.loaded.connect(_on_space_loaded)
	runtime.resolved.connect(func(_u: String, _m: Dictionary) -> void: leave())
	runtime.closed.connect(leave)
	track(local)


## The local avatar whose pose is sent. Its teleports (spawn, portal,
## respawn) are flagged so the server does not treat them as speeding.
func track(local: AvatarController) -> void:
	avatar = local
	avatar.teleported.connect(func(_xf: Transform3D) -> void:
		if room:
			room.teleported())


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
	if not room.start(session, path, identity.seed_for(session), display_name, avatar_url):
		room = null
		return false
	set_process(true)
	set_physics_process(true)
	return true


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


## Someone in view is moving (keeps the frame rate up, QualityManager).
func anyone_moving() -> bool:
	for r: RemoteAvatar in _remotes.values():
		if r.visible and r.speed > 0.2:
			return true
	return false


## Everyone in the room, you included: [{id, name, avatar_url, key}].
func users() -> Array:
	return _users.values()


## The person's identity key (hex), "" if unknown: stable across names.
func user_key(id: int) -> String:
	return _users.get(id, {}).get("key", "")


func user_name(id: int) -> String:
	return _users.get(id, {}).get("name", "#%d" % id)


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
		match local.animator.current_node():
			&"sit":
				return RemoteAvatar.ANIM_SIT
			&"wave":
				return RemoteAvatar.ANIM_WAVE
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


func _process(_delta: float) -> void:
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
		r.visible = true
		r.apply(s)
	for id in _remotes.keys():
		if not _seen.has(id):
			_remotes[id].visible = false  # out of view for now; Leave frees it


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
				"stopped":
					# Refused at the session (ban, allowlist): unless a kick
					# already said why.
					if not _rejoining and _problem in ["", "connection_lost"] and e.message != "left the room":
						_report("not_allowed", e.message)
		"welcome":
			your_id = e.id
			_users.clear()
			for u: Dictionary in e.users:
				_users[u.id] = u
			users_changed.emit()
		"join":
			var u: Dictionary = e.user
			if not u.is_empty():
				_users[u.id] = u
				var r: RemoteAvatar = _remotes.get(u.id)
				if r:  # we saw them in a snapshot before the Join
					r.name_tag.text = u.name
				users_changed.emit()
		"leave":
			_users.erase(e.id)
			_remove(e.id)
			users_changed.emit()
		"chat":
			if is_muted(e.id):
				return
			var r: RemoteAvatar = _remotes.get(e.id)
			if r:
				r.say(e.text)
			chat_received.emit(e.id, user_name(e.id), e.text)
		"emote":
			var r: RemoteAvatar = _remotes.get(e.id)
			if r and r.animator:
				r.animator.play_gesture(&"wave" if e.emote == 1 else &"sit")
		"kicked":
			kicked.emit(e.message)
			match int(e.get("code", 0)):
				KICK_BANNED:
					_report("banned", e.message)
				KICK_REPLACED:
					_report("replaced", e.message)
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
		"error":
			push_warning("room: %s" % e.message)


func _spawn(id: int) -> RemoteAvatar:
	var u: Dictionary = _users.get(id, {})
	var r := RemoteAvatar.new()
	r.setup(id, u.get("name", ""), u.get("avatar_url", ""))
	remote_parent.add_child(r)
	_remotes[id] = r
	return r


func _remove(id: int) -> void:
	var r: RemoteAvatar = _remotes.get(id)
	if r:
		_remotes.erase(id)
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
