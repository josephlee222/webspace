class_name CreatorServers
extends RefCounted
## The servers this person may publish to, and which server space each project
## goes to. Servers come from invite links (webspace://host/_invite/<code>) or
## from a server that already counts the person as a creator; each is {origin,
## role, prefix, added}, kept in user://creator/servers.json. A project's link
## to its server space is server.json in its folder: {origin, id, path, base,
## asks}, where `base` is the live revision the person last published or saw (a
## publish sends it, so nobody overwrites a newer one by accident).

const FILE := "servers.json"
const LINK := "server.json"
const FORMAT := "webspace-creator-servers/1"
const INVITE_PATH := "/_invite/"
## Invite codes are base64url; this is well past wsd's.
const CODE_MAX := 128

static var root := CreatorProjects.ROOT

var servers: Array[Dictionary] = []


func _init() -> void:
	load_list()


func load_list() -> void:
	servers.clear()
	var d: Variant = _read_json(root.path_join(FILE))
	if d is Dictionary and d.get("format") == FORMAT:
		for s: Variant in d.get("servers", []):
			if s is Dictionary and String(s.get("origin", "")) != "":
				servers.append({origin = String(s.origin), role = String(s.get("role", "")),
					prefix = String(s.get("prefix", "/")), added = int(s.get("added", 0))})


func find(origin: String) -> Dictionary:
	for s in servers:
		if s.origin == origin:
			return s
	return {}


## Adds or updates a server (after a sign-in or an invite).
func put(origin: String, role: String, prefix: String) -> void:
	var s := find(origin)
	if s.is_empty():
		servers.append({origin = origin, role = role, prefix = prefix, added = int(Time.get_unix_time_from_system())})
	else:
		s.role = role
		s.prefix = prefix
	_save()


func remove(origin: String) -> void:
	servers = servers.filter(func(s: Dictionary) -> bool: return s.origin != origin)
	_save()


func _save() -> void:
	var doc := {"format": FORMAT, "servers": servers}
	CreatorProjects.write_file(root.path_join(FILE), JSON.stringify(doc, "  ").to_utf8_buffer())


# --- a project's server space ------------------------------------------------

## {origin, id, path, base, asks} for the project in `folder`, or {}.
static func link(folder: String) -> Dictionary:
	var d: Variant = _read_json(folder.path_join(LINK))
	if not d is Dictionary or String(d.get("origin", "")) == "" or String(d.get("id", "")) == "":
		return {}
	return {origin = String(d.origin), id = String(d.id), path = String(d.get("path", "")),
		base = int(d.get("base", 0)), asks = bool(d.get("asks", false))}


static func set_link(folder: String, l: Dictionary) -> bool:
	if l.is_empty():
		return DirAccess.remove_absolute(folder.path_join(LINK)) == OK
	var keep := {"origin": l.origin, "id": l.id, "path": l.path, "base": int(l.get("base", 0)),
		"asks": bool(l.get("asks", false))}
	return CreatorProjects.write_file(folder.path_join(LINK), JSON.stringify(keep, "  ").to_utf8_buffer())


## The JSON in `path`, or null when it is missing or broken (quietly).
static func _read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		return null
	var json := JSON.new()
	return json.data if json.parse(FileAccess.get_file_as_string(path)) == OK else null


# --- invites -------------------------------------------------------------------

## Whether `address` is an invite link.
static func is_invite(address: String) -> bool:
	return not invite_of(address).is_empty()


## {origin, code} of an invite link (webspace://host/_invite/<code>, or its
## https form), or {}.
static func invite_of(address: String) -> Dictionary:
	var a := address.strip_edges()
	var at := a.find(INVITE_PATH)
	if at < 0 or not a.contains("://"):
		return {}
	var origin := CreatorServer.origin_of(a.left(at) + "/")
	var code := a.substr(at + INVITE_PATH.length()).get_slice("?", 0).get_slice("#", 0)
	if origin == "" or code == "" or code.length() > CODE_MAX:
		return {}
	for ch in code:
		if not (ch.is_valid_identifier() or ch == "-" or ch.is_valid_int()):
			return {}
	# The path before the invite must be the server's root.
	if a.left(at).get_slice("://", 1).contains("/"):
		return {}
	return {origin = origin, code = code}


# --- addresses -------------------------------------------------------------------

## A space path from a title under `prefix`: "/make/pond-garden".
static func path_for(title: String, prefix: String) -> String:
	var slug := ""
	for ch in title.to_lower().strip_edges():
		if "abcdefghijklmnopqrstuvwxyz0123456789".contains(ch):
			slug += ch
		elif not slug.ends_with("-") and slug != "":
			slug += "-"
	slug = slug.trim_suffix("-").left(40).trim_suffix("-")
	if slug == "":
		slug = "my-space"
	return prefix.trim_suffix("/") + "/" + slug


## The address people open: "https://host/path".
static func address_of(origin: String, path: String) -> String:
	return origin + path


## The address to share: "webspace://host/path" (opens the app, or the
## space's page in a browser).
static func share_link(origin: String, path: String) -> String:
	return "webspace://" + CreatorServer.host_of(origin) + path
