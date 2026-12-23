class_name SpaceInfoModel
extends ScreenModel
## About this space: its title and description, who made it, the spaces it was
## remixed from and who is here (from the open space, passed by AppCommands),
## and where this person stands with remixing it (from its server,
## docs/creating.md "Remixing"). Asking, taking the request back and
## remixing run here; a remix becomes a new project on this device, and
## `remixed` opens it in the editor.

signal open_requested(address: String)
signal share_requested
## The copy is project `id`.
signal remixed(id: String)

## What the person can do about a version of their own: nothing (its maker
## lets nobody, or it wasn't made in the app), ask, wait for the answer, ask
## again later, remix now, or do it in the app (a browser has no editor).
enum Remix { NONE, ASK, ASKED, LATER, MAY, IN_APP }

## func(origin) -> CreatorServer (the app's publisher has one per server).
var server_for := Callable()
## Where remixes go; tests point it at a scratch folder.
var projects := CreatorProjects.new()
var url := ""
var title := ""
var description := ""
var in_room := false
var people := 0
var credits: Array = []
## The space's picture, kept as the remix's own.
var picture: Texture2D
## The server's answer about the space ({} until it comes, or for none).
var info := {}
## The message to its maker, kept while the panel is closed and opened.
var message := ""
var busy := false
## Why the last try failed, "" for none.
var failure := ""
var _load := 0  # which load an answer belongs to


func set_from(args: Dictionary) -> void:
	var was := url
	url = args.get("url", "")
	title = args.get("title", "")
	description = args.get("description", "")
	in_room = args.get("in_room", false)
	people = int(args.get("people", 0))
	credits = args.get("credits", [])
	picture = args.get("picture")
	failure = ""
	if url != was:
		info = {}
		message = ""
	notify_changed()
	load_info()


## Asks the server about the space: first as anyone, and only where remixing
## is on also as this person, who may have asked already.
func load_info() -> void:
	var s := _server()
	if s == null:
		info = {}
		return
	_load += 1
	var mine := _load
	var r := await s.remix_info(_path(), false)
	if r.ok and String(r.body.get("who", "")) != CreatorRemix.NOBODY and not WebPage.hosted():
		var signed := await s.remix_info(_path())
		if signed.ok:
			r = signed
	if mine != _load:
		return  # another space since
	if r.ok:
		info = r.body
	elif r.error != "network":
		info = {}
	notify_changed()


func _server() -> CreatorServer:
	var origin := ServerSpaces.origin_of(url)
	return server_for.call(origin) if origin != "" and server_for.is_valid() else null


func _path() -> String:
	return ServerSpaces.path_of(url)


## The lines under the description: [{icon, text, detail, address}],
## `address` where a tap goes.
func facts() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not info.is_empty():
		var by := String(info.get("by", ""))
		var version := int(info.get("revision", 0))
		var when := CreatorPublisher.when(String(info.get("at", "")))
		if by != "":
			out.append(_fact(&"user", tr("Made by %s") % by, tr("Version %d · %s") % [version, when]))
		else:
			out.append(_fact(&"history", tr("Version %d") % version, when))
	for i in credits.size():
		var c: Dictionary = credits[i]
		out.append(_fact(&"git-fork", (tr("Remixed from %s") if i == 0 else tr("Which came from %s")) % c.title,
			tr("by %s") % c.by if c.by != "" else "", c.address))
	if in_room:
		out.append(_fact(&"users", tr_n("%d person here now", "%d people here now", people) % people))
	return out


static func _fact(icon: StringName, text: String, detail := "", address := "") -> Dictionary:
	return {icon = icon, text = text, detail = detail, address = address}


func remix_state() -> Remix:
	if info.is_empty() or String(info.get("who", CreatorRemix.NOBODY)) == CreatorRemix.NOBODY:
		return Remix.NONE
	if WebPage.hosted():
		return Remix.IN_APP
	match String(info.get("state", "")):
		"may":
			return Remix.MAY
		"asked":
			return Remix.ASKED
		"later":
			return Remix.LATER
	return Remix.ASK if String(info.who) == CreatorRemix.ALLOWED else Remix.MAY


## What the card says about it.
func remix_text() -> String:
	var by := String(info.get("by", ""))
	var maker := by if by != "" else tr("The maker")
	match remix_state():
		Remix.ASK:
			return tr("%s allows remixes when asked. You get a copy in the editor, with every block, piece and rule.") % maker
		Remix.ASKED:
			return tr("You asked to remix this. %s hasn't answered yet: look here again later.") % maker
		Remix.LATER:
			var days := days_left()
			return tr_n("%s said not now. You can ask again in %d day.", "%s said not now. You can ask again in %d days.", days) \
				% [maker, days]
		Remix.MAY:
			return tr("You get a copy in the editor, with every block, piece and rule. It will say it came from here.")
		Remix.IN_APP:
			return tr("Open this space in the 3D Webspace app to make a version of your own.")
	return ""


## Who reads the message, under it.
func asks_as() -> String:
	var by := String(info.get("by", ""))
	return tr("%s sees your name (%s) and this message.") % [by if by != "" else tr("The maker"), CreatorRemix.my_name()]


## Days until someone told Not now may ask again.
func days_left() -> int:
	var again := Time.get_unix_time_from_datetime_string(String(info.get("again", "")).left(19))
	return maxi(ceili((again - Time.get_unix_time_from_system()) / 86400.0), 1)


func ask() -> void:
	await _try(func(s: CreatorServer) -> Dictionary:
		return await s.ask_remix(_path(), CreatorRemix.my_name(), message.strip_edges()))


func take_back() -> void:
	await _try(func(s: CreatorServer) -> Dictionary: return await s.unask_remix(_path()))


## Runs `call_` (func(server) -> an answer) and reads where things stand after.
func _try(call_: Callable) -> void:
	if busy:
		return
	busy = true
	failure = ""
	notify_changed()
	var s := _server()
	var r: Dictionary = await call_.call(s)
	if not r.ok:
		failure = ErrorCatalog.creator_text(r, Places.host_of(url))
	await load_info()
	busy = false
	notify_changed()


## Downloads the copy and makes it a project.
func remix() -> void:
	if busy:
		return
	busy = true
	failure = ""
	notify_changed()
	var s := _server()
	var host := Places.host_of(url)
	var called := tr("%s remix") % title
	var img := picture.get_image() if picture else null
	var r := await s.remix_zip(_path())
	var id := ""
	if r.ok:
		id = await CreatorUpload.on_worker(s, _unpack.bind(called, r.body, img))
		if id == "":
			failure = tr("The copy couldn't be opened. Is the device's storage full?")
	else:
		failure = ErrorCatalog.creator_text(r, host)
	busy = false
	notify_changed()
	if id != "":
		remixed.emit(id)


func _unpack(called: String, zip: PackedByteArray, img: Image) -> String:
	var id := CreatorZip.unpack(projects, called, zip, true)
	if id != "" and img:
		projects.set_picture(id, img)
	return id


func share() -> void:
	share_requested.emit()


func open_credit(address: String) -> void:
	open_requested.emit(address)
