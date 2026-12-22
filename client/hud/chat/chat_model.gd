class_name ChatModel
extends ScreenModel
## The room's text chat and people (plans M4.9, M6.12; split from ChatPanel
## in S4): the lines, the unread count, who is here and who is muted, and
## what shows over the world (Settings > Display > Chat over the world). It
## wraps a PresenceSync; the chat views (ChatLog, ChatHistory, ChatComposer,
## PeopleSheet) read it and ChatPanel puts them together.
##
## A line is a Dictionary: {seq, who, text, key, mention, space, role}.
## `who` "" is a note from the app; `key` (the sender's identity key) picks
## the name's colour and finds them again for the person card; `mention`
## means someone wrote your name; `space` marks a line from the space's
## logic (v0.2 M10.11), `who` being the space's name; `role` is the
## sender's role on this server ("owner", "moderator" or "", v0.3 M15.9).
##
## Each person in `people` also says their role and whether you muted or
## blocked them; person_requested asks the panel to open their card.

signal line_added(line: Dictionary)
## Joined (true) or left (false) a room.
signal room_changed(in_room: bool)
signal people_changed
## Left the room: every line is gone.
signal cleared
signal unread_changed(count: int)
## Open the person card for `id` (a people row or a name in the history).
signal person_requested(id: int)

## Lines kept for the history panel.
const KEEP := 50
## What shows over the world (Settings > Display > Chat over the world).
const OVERLAY_ALL := "all"
const OVERLAY_MENTIONS := "mentions"
const OVERLAY_OFF := "off"

## A PresenceSync, or null (tests add lines by hand).
var presence: Object
## OVERLAY_ALL, OVERLAY_MENTIONS or OVERLAY_OFF; unread counts everything.
var overlay := OVERLAY_ALL
## Settings > Display > NPC lines in chat.
var npc_lines := true
var lines: Array[Dictionary] = []
var in_room := false
## The people here (RoomPeople.users()): [{id, name, key, shown, tag,
## role, muted, blocked}]; `shown` is the name to show
## (PersonNames), `tag` their key tag ("#k3f9q").
var people: Array = []
## Keys you muted for everyone in this room (a moderator's mute, M15.11):
## the server knows; this remembers it for the card's Unmute.
var room_muted: Dictionary = {}
## The chat is open: new lines are being read, not unread.
var reading := false
var unread := 0:
	set(value):
		if value != unread:
			unread = value
			unread_changed.emit(value)

var _seq := 0


func attach(p: Object) -> void:
	presence = p
	p.room_state_changed.connect(_on_room_state)
	p.chat_received.connect(_on_chat)
	p.people.changed.connect(refresh_people)
	if p.has_signal(&"notice"):
		p.notice.connect(func(text: String) -> void: add_line("", text))
	refresh_people()


## Settings > Display > Chat over the world.
func bind_settings() -> void:
	Settings.on(UserSettings.CHAT_OVERLAY, func(v: Variant) -> void: overlay = String(v))
	Settings.on(UserSettings.NPC_CHAT, func(v: Variant) -> void: npc_lines = bool(v))


## Adds a line; returns it.
func add_line(who: String, text: String, key := "", mention := false, role := "") -> Dictionary:
	_seq += 1
	var line := {seq = _seq, who = who, text = text, key = key if key != "" else who, mention = mention, space = false,
		role = role}
	return _add(line)


## Adds a line from the space's logic, labelled with the space's name and
## drawn so no person's line can look like it.
func add_space_line(space_name: String, text: String) -> Dictionary:
	_seq += 1
	return _add({seq = _seq, who = space_name, text = text, key = "", mention = false, space = true})


## Adds what an NPC said (v0.3 M17.10), marked with a robot so no person
## can pass for one; nothing when Settings > Display > NPC lines in chat is
## off (the bubble over its head still shows it). Returns the line or {}.
func add_npc_line(npc_name: String, text: String) -> Dictionary:
	if not npc_lines:
		return {}
	_seq += 1
	return _add({seq = _seq, who = npc_name, text = text, key = "", mention = false, space = false, npc = true})


func _add(line: Dictionary) -> Dictionary:
	lines.append(line)
	if lines.size() > KEEP:
		lines = lines.slice(lines.size() - KEEP)
	line_added.emit(line)
	return line


## The last `n` lines, oldest first.
func last(n: int) -> Array:
	return lines.slice(maxi(lines.size() - n, 0))


## Whether `line` shows over the world (the history has every line).
func shows_over_world(line: Dictionary) -> bool:
	if line.get("npc", false):
		return false  # its speech bubble is over the world already
	if overlay == OVERLAY_ALL:
		return true
	return overlay == OVERLAY_MENTIONS and (line.mention or line.who == "" or line.get("space", false))


## Sends `text` (trimmed); false when there was nothing to send. Not added
## here: the room echoes every message to everyone, the sender included, so
## it shows once, and only if it was delivered.
func send(text: String) -> bool:
	text = text.strip_edges()
	if text == "":
		return false
	if presence:
		presence.send_chat(text)
	return true


func is_you(id: int) -> bool:
	return presence != null and id == presence.your_id


func is_muted(id: int) -> bool:
	return presence != null and presence.people.is_muted(id)


func mute(id: int, on: bool) -> void:
	if presence:
		presence.people.mute(id, on)
		refresh_people()


func is_blocked(id: int) -> bool:
	return presence != null and presence.people.is_blocked(id)


## Blocks (or unblocks) `id` on this server, on this device.
func block(id: int, on: bool) -> void:
	if presence:
		presence.people.block(id, on)


## "owner", "moderator" or "".
func role_of(id: int) -> String:
	for p: Dictionary in people:
		if int(p.id) == id:
			return str(p.get("role", ""))
	return ""


## Whether you may remove or mute `id` in this room (your role outranks
## theirs).
func can_moderate(id: int) -> bool:
	return presence != null and presence.people.can_moderate(id)


## The person here with `id`, or {}.
func person(id: int) -> Dictionary:
	for p: Dictionary in people:
		if int(p.id) == id:
			return p
	return {}


## Opens the card of whoever has `key` (a name tapped in the history);
## false when they have left.
func request_person_by_key(key: String) -> bool:
	for p: Dictionary in people:
		if str(p.get("key", "")) == key and key != "":
			person_requested.emit(int(p.id))
			return true
	return false


## A moderator action ("kick", "mute", "unmute"): {ok, error, message}.
func moderate(id: int, action: String) -> Dictionary:
	if presence == null:
		return {ok = false, error = "network", message = ""}
	var key := str(person(id).get("key", ""))
	var r: Dictionary = await presence.people.moderate(id, action)
	if r.ok and key != "":
		if action == "mute":
			room_muted[key] = true
		else:
			room_muted.erase(key)
	return r


func is_room_muted(key: String) -> bool:
	return room_muted.has(key)


## Reports `id` to this server's host: {ok, error, message}.
func report(id: int, reason: String, note: String) -> Dictionary:
	if presence == null:
		return {ok = false, error = "network", message = ""}
	return await presence.people.report(id, reason, note)


func refresh_people() -> void:
	set_people(presence.people.users() if presence else [])


## Shows `users` ([{id, name, key}]) as the people here, each with the
## name to show (tagged when two share a name).
func set_people(users: Array) -> void:
	var shown := PersonNames.shown(users)
	people = []
	for u: Dictionary in users:
		var p := u.duplicate()
		var id := int(u.id)
		p.shown = shown.get(id, u.name)
		p.tag = PersonNames.key_tag(str(u.key)) if str(u.get("key", "")) != "" else ""
		if presence:
			p.role = presence.people.role_of(id)
			p.muted = presence.people.is_muted(id)
			p.blocked = presence.people.is_blocked(id)
		else:
			p.role = str(u.get("role", ""))
			p.muted = bool(u.get("muted", false))
			p.blocked = bool(u.get("blocked", false))
		people.append(p)
	_sort_people()
	people_changed.emit()


## Puts `people` in order again: you first, then the nearest (v0.3.1
## review B8: in join order you were last on a busy space). Emits
## people_changed only when the order changed, so the open People sheet can
## ask every second without rebuilding its rows.
func reorder_people() -> void:
	var before := people.map(func(p: Dictionary) -> int: return int(p.id))
	_sort_people()
	if people.map(func(p: Dictionary) -> int: return int(p.id)) != before:
		people_changed.emit()


func _sort_people() -> void:
	var far := {}
	for p: Dictionary in people:
		far[int(p.id)] = -1.0 if is_you(int(p.id)) else (presence.people.distance_to(int(p.id)) if presence else INF)
	people.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da: float = far[int(a.id)]
		var db: float = far[int(b.id)]
		if da != db:
			return da < db
		return String(a.shown).naturalnocasecmp_to(String(b.shown)) < 0)


## True when `text` has `name` as a whole word (any case). The default
## "Guest" never counts: everyone starts with it.
static func mentions(text: String, name: String) -> bool:
	name = name.strip_edges()
	if name.length() < 2 or name == UserSettings.DEFAULTS[UserSettings.DISPLAY_NAME]:
		return false
	var re := RegEx.create_from_string("(?i)(?<![\\p{L}\\p{N}_])" + _regex_escape(name) + "(?![\\p{L}\\p{N}_])")
	return re != null and re.search(text) != null


static func _regex_escape(s: String) -> String:
	var out := ""
	for ch in s:
		out += ("\\" + ch) if ch in "\\.^$|?*+()[]{}-/" else ch
	return out


## The id the server's own lines come from (no person has it): wsd's
## broadcasts and its "Restarting" notice (0.4.0 R.9).
const SERVER_ID := 0


func _on_chat(id: int, user_name: String, text: String) -> void:
	if id == SERVER_ID:
		add_space_line(tr("Server"), text)
		if not reading:
			unread += 1
		return
	var own := is_you(id)
	var mention := not own and presence != null and mentions(text, presence.display_name)
	add_line(user_name, text, presence.people.user_key(id) if presence else "", mention, presence.people.role_of(id) if presence else "")
	if mention:
		Haptics.mention()
	if not own and not reading:
		unread += 1


func _on_room_state(state: String, _message: String) -> void:
	match state:
		"joined":
			_set_in_room(true)
		"idle":
			if presence and presence.room != null:
				return  # between retries, not left
			_set_in_room(false)
			unread = 0
			room_muted.clear()
			lines.clear()
			cleared.emit()
	refresh_people()


func _set_in_room(on: bool) -> void:
	in_room = on
	room_changed.emit(on)
