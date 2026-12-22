class_name PresenceSync
extends Node
## Multiplayer presence for the open space: joins the space's room when the
## manifest has a session API, sends the local avatar's pose, and passes on
## what the room says. `people` (RoomPeople) is everyone else in it.
##
##   SpaceRuntime.loaded -> RoomConnection.start (worker thread: session,
##   WebSocket, snapshots) -> poll() events + people.pose() each frame
##
## Leaving a space (or opening another) stops the room. Only scene-tree work
## happens here; networking and decoding run on RoomConnection's thread.
##
## With custom_avatar set, the room connection uploads that file to the
## space's server at join and others see it (RoomPeople shows theirs).

## The room connection changed state: idle, authenticating, connecting,
## joining, joined, waiting (retrying), needs_password, stopped.
signal room_state_changed(state: String, message: String)
signal chat_received(id: int, user_name: String, text: String)
## The room says this space is password protected: call submit_password().
signal password_needed(wrong: bool)
signal kicked(message: String)
## Something went wrong in the room while the space stays open: one of
## PROBLEM_KINDS, for the error catalogue. "ok" when it is over (joined again).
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
## answer's "saves"): the app may suggest a backup.
signal space_saves

## Seconds in the background before the room is left.
const PAUSE_GRACE_S := 10.0
## Every kind `problem` can carry (ErrorCatalog has an entry for each).
const PROBLEM_KINDS := ["connection_lost", "needs_password", "kicked", "banned", "not_allowed", "replaced", "room_full",
	"app_too_old"]
## Kick reasons from proto/webspace.fbs (KickReason).
const KICK_KICKED := 1
const KICK_BANNED := 2
const KICK_ROOM_CLOSED := 3
const KICK_SERVER_SHUTDOWN := 4
## The space needs a newer app (logic.json min_app).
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
## Rejoin delay after the server closed the room or restarted.
const REJOIN_AFTER_S := 3.0

var runtime: SpaceRuntime
## Who is in the room.
var people := RoomPeople.new()
var avatar: AvatarController:
	set(v):
		avatar = v
		people.you = v
var identity: IdentityStore
var display_name := "Guest"
## "builtin:<name>" from AvatarCatalog: what others see when no custom
## avatar is shared. Change it (and custom_avatar) with set_avatar().
var avatar_url := "builtin:" + String(AvatarCatalog.DEFAULT)
## Your imported avatar's id (AvatarLibrary) to share, "" for none.
var custom_avatar := ""

var room: RefCounted:  # RoomConnection
	set(v):
		room = v
		people.room = v
var your_id: int:
	get:
		return people.your_id
## The protocol version of the room's last Welcome: 3 and up speak space logic.
var room_protocol := 0
## The room joined: its space path ("/plaza") and instance (the debug
## menu's Logic page asks the server about it).
var room_space := ""
var room_instance := 0
## The session API's address (the room's server).
var room_session := ""
var state := "idle"
## No room is joined while this is on: in a browser, the person is still
## saying who they are (AppVisit).
var held := false:
	set(v):
		if v == held:
			return
		held = v
		if v:
			leave()
		elif runtime and runtime.state == SpaceRuntime.State.READY and runtime.current_url != "":
			join(runtime.current_manifest)

var _password_sent := false
var _manifest: Dictionary = {}
var _problem := ""
var _rejoining := false


func _init() -> void:
	people.name = "People"
	add_child(people)


## Settings > Identity > Separate identity for each server, and You > Show
## custom avatars.
func bind_settings() -> void:
	Settings.on(self, UserSettings.SEPARATE_IDENTITY, func(v: Variant) -> void: identity.separate = bool(v))
	Settings.on(self, UserSettings.SHOW_CUSTOM_AVATARS, func(v: Variant) -> void: people.show_custom = String(v))


func _ready() -> void:
	if identity == null:
		identity = IdentityStore.new()
	set_process(false)
	set_physics_process(false)


## Hooks the runtime and the local avatar. Safe to call once both exist.
func attach(rt: SpaceRuntime, local: AvatarController) -> void:
	runtime = rt
	people.shared.fetch = rt.fetch_asset
	people.shared.release = rt.release_asset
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
	if held:
		return false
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
	people.api.origin = IdentityStore.origin_of(session)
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
	people.clear()
	_password_sent = false
	set_process(false)
	set_physics_process(false)
	_set_state("idle", "")


## The app went to the background (AppLifecycle.paused): the room is left after
## PAUSE_GRACE_S unless the app comes back first, so others don't see a frozen
## avatar and the socket stops using battery.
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


## Letters for key tags: no 0/o, 1/l/i or u, which read alike.
const TAG_ALPHABET := "23456789abcdefghjkmnpqrstvwxyz"
const TAG_CHARS := 5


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
	people.pose(delta)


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
					people.fetch_roles()
					if room.has_method(&"get_space_saves") and room.get_space_saves():
						space_saves.emit()
				"stopped":
					# Refused at the session (ban, allowlist): unless a kick
					# already said why.
					if not _rejoining and _problem in ["", "connection_lost"] and e.message != "left the room":
						_report("not_allowed", e.message)
		"welcome":
			room_protocol = int(e.get("protocol", 2))
			room_instance = int(e.get("instance", 0))
			people.welcome(e.id, e.users)
		"join":
			people.joined(e.user)
		"leave":
			people.left(e.id)
		"chat":
			if people.said(e.id, e.text):
				chat_received.emit(e.id, people.shown_name(e.id), e.text)
		"emote":
			people.emoted(e.id, int(e.emote))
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
