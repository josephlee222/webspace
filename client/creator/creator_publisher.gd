class_name CreatorPublisher
extends Node
## Takes the open project to a server (docs/creating.md "Test and publish"):
## picks or makes its server space, uploads the source by hash, builds the
## draft and reads its report, publishes it, and keeps the space's revisions
## and editors in view. The Publish sheet and Test on server show its state; it
## talks to servers through CreatorServer nodes of its own.
##
## A publish says which live revision the project last saw (the link's
## `base`): when someone else published since, the server refuses it and
## `conflict` is set, and the person chooses to replace theirs or to open
## theirs as a copy.

signal changed
## A draft built cleanly for Test on server: open `address`.
signal draft_ready(address: String, origin: String, path: String, authorization: String)

enum Phase { IDLE, WORKING, REPORT, PUBLISHED, FAILED }

var servers := CreatorServers.new()
var identity: IdentityStore
var projects: CreatorProjects
var project_id := ""
var phase := Phase.IDLE
## What it is doing now ("Uploading…"), for the sheet.
var step := ""
## 0..1 of the upload, or -1 while it can't tell.
var progress := -1.0
## The last draft build's report (server internal/creator Report), or {}.
var report := {}
## The server space as the API shows it (revisions, editors, can...), or {}.
var space := {}
## {origin, id, path, base}: where this project publishes, or {}.
var link := {}
## The last failure: {error, message}.
var failure := {}
## The last publish was refused: someone published a newer revision.
var conflict := false
## The revision the last publish made live.
var published := 0
## Who may remix the space, and who asks to.
var remix := CreatorRemix.new(self)
## Saves the open project and answers "" or why it couldn't (the model's).
var save_project: Callable = func() -> String: return ""
var _servers := {}  # origin -> CreatorServer


## Starts on project `id` (the editor opened it).
func open_project(id: String, p: CreatorProjects) -> void:
	projects = p
	project_id = id
	link = CreatorServers.link(p.folder(id)) if id != "" else {}
	phase = Phase.IDLE
	report = {}
	space = {}
	failure = {}
	conflict = false
	published = 0
	changed.emit()
	if bool(link.get("asks", false)):
		refresh()  # people may have asked since: the editor counts them


func busy() -> bool:
	return phase == Phase.WORKING


## The CreatorServer for `origin` (made on first use).
func server(origin: String) -> CreatorServer:
	if not _servers.has(origin):
		var s := CreatorServer.new(origin, identity)
		add_child(s)
		_servers[origin] = s
	return _servers[origin]


## The address the space has (or will have) on its server.
func address() -> String:
	return CreatorServers.address_of(link.origin, link.path) if not link.is_empty() else ""


func share_link() -> String:
	return CreatorServers.share_link(link.origin, link.path) if not link.is_empty() else ""


## The space's revisions for the sheet, newest first: [{n, title, when, by,
## live, bytes}] ("by" is "you", "admin" or a short key).
func revisions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var live := int(space.get("live", 0))
	for r: Dictionary in space.get("revisions", []):
		out.push_front({n = int(r.n), title = String(r.get("title", "")), when = when(String(r.get("at", ""))),
			by = who(String(r.get("by", ""))), live = int(r.n) == live, bytes = int(r.get("bytes", 0))})
	return out


## A server's time ("2026-12-20T10:00:00.5Z") for people, "" for none.
static func when(at: String) -> String:
	var unix := int(Time.get_unix_time_from_datetime_string(at.left(19)))  # UTC
	return Places.when(unix) if unix > 0 else ""


## How the sheet names a key: "you" for this person, a short key otherwise.
func who(k: String) -> String:
	if k == "admin":
		return tr("the host")
	if not link.is_empty() and k == server(link.origin).key():
		return tr("you")
	return short_key(k)


static func short_key(k: String) -> String:
	return k.left(10) + "…" if k.length() > 10 else k


# --- invites and servers -----------------------------------------------------

## Accepts an invite: signs in, redeems the code and keeps the server.
func join(invite: Dictionary) -> Dictionary:
	var s := server(invite.origin)
	_work(tr("Joining %s…") % CreatorServer.host_of(invite.origin))
	var r := await s.redeem(invite.code)
	if r.ok:
		r = await s.me()
	if r.ok:
		servers.put(invite.origin, String(r.body.get("role", "")), String(r.body.get("prefix", "/")))
		_idle()
	else:
		_fail(r)
	return r


## Checks a server the person typed: they must be a creator there already.
func add_server(origin: String) -> Dictionary:
	var s := server(origin)
	_work(tr("Signing in to %s…") % CreatorServer.host_of(origin))
	var r := await s.me()
	if r.ok and String(r.body.get("role", "")) == "":
		r = {ok = false, status = 403, error = "not_creator", body = r.body,
			message = tr("This server hasn't made you a creator. Ask its host for an invite link.")}
	if r.ok:
		servers.put(origin, String(r.body.role), String(r.body.get("prefix", "/")))
		_idle()
	else:
		_fail(r)
	return r


# --- the space -----------------------------------------------------------------

## Chooses where the project publishes: a new space at `path` on `origin`.
## Keeps an existing link to the same place.
func choose(origin: String, path: String, title: String) -> Dictionary:
	if not link.is_empty() and link.origin == origin and link.path == path:
		return await refresh()
	_work(tr("Making the space on %s…") % CreatorServer.host_of(origin))
	var r := await server(origin).create_space(path, title)
	if not r.ok:
		_fail(r)
		return r
	link = {origin = origin, id = String(r.body.id), path = String(r.body.path), base = int(r.body.get("live", 0))}
	CreatorServers.set_link(projects.folder(project_id), link)
	space = r.body
	_idle()
	return r


## Reads the space's revisions, editors and draft.
func refresh() -> Dictionary:
	if link.is_empty():
		return {ok = false, error = "no_space", message = ""}
	var r := await server(link.origin).space(link.id)
	if r.ok:
		space = r.body
		_keep_asks()
		changed.emit()
	elif r.error == "not_found":
		forget()  # deleted on the server: choose again
	return r


## Remembers with the project that people may ask to remix it, so the start
## page only asks servers about spaces that take requests (CreatorRequests).
func _keep_asks() -> void:
	if bool(link.get("asks", false)) != remix.takes_requests():
		link.asks = remix.takes_requests()
		CreatorServers.set_link(projects.folder(project_id), link)


## Unlinks the project from its server space (the space stays there).
func forget() -> void:
	link = {}
	space = {}
	CreatorServers.set_link(projects.folder(project_id), {})
	changed.emit()


## Deletes the space from its server; the project stays here, unlinked. Its
## host can bring the space back for Contract.DELETED_SPACE_DAYS.
func delete_space() -> Dictionary:
	if link.is_empty():
		return {ok = false, error = "no_space", message = ""}
	_work(tr("Deleting %s…") % String(link.path))
	var r := await server(link.origin).delete_space(link.id)
	if r.ok or r.error == "not_found":  # gone already is as good
		report = {}
		published = 0
		_idle()
		forget()
		return {ok = true, error = "", message = ""}
	_fail(r)
	return r


## Saves, uploads the source and builds the draft: the report.
func build() -> Dictionary:
	if link.is_empty():
		return {ok = false, error = "no_space", message = ""}
	conflict = false
	report = {}
	_work(tr("Saving…"))
	var why: String = save_project.call()
	if why != "":
		var f := {ok = false, error = "local", message = why}
		_fail(f)
		return f
	var s := server(link.origin)
	if source_version() > CreatorPieces.PLAIN_VERSION:
		var who_am_i := await s.me()
		if not who_am_i.ok or int(who_am_i.body.get("voxspace", CreatorPieces.PLAIN_VERSION)) < source_version():
			if who_am_i.ok:
				who_am_i = {ok = false, error = "local", message = tr(
					"%s runs an older version that can't build this space yet. Ask its host to update it.")
					% CreatorServer.host_of(link.origin)}
			_fail(who_am_i)
			return who_am_i
	_work(tr("Uploading…"))
	var up := await CreatorUpload.upload(s, link.id, projects.source_dir(project_id), _on_progress)
	if not up.ok:
		_fail(up)
		return up
	_work(tr("Building on the server…"))
	var r := await s.draft(link.id)
	if not r.ok:
		_fail(r)
		return r
	report = r.body if r.body is Dictionary else {}
	phase = Phase.REPORT
	step = ""
	changed.emit()
	return r


## The voxspace.json version of the saved source (a server builds up to its
## own newest one).
func source_version() -> int:
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(
		projects.source_dir(project_id).path_join(CreatorProjects.SOURCE_FILE)))
	return int(doc.get("version", 0)) if doc is Dictionary else 0


## Test on server: builds, then hands the draft's address over. Try a round
## also puts `stand_ins` players in it who walk about, so one person can see
## a game for several.
func test(stand_ins := 0) -> Dictionary:
	var r := await build()
	if r.ok and bool(report.get("ok", false)):
		if stand_ins > 0:
			_work(tr("Bringing in stand-in players…"))
			var put := await server(link.origin).set_stand_ins(link.id, stand_ins)
			if not put.ok:
				_fail(put)
				return put
			_idle()
		var path := String(link.path) + "~draft"
		var s := server(link.origin)
		draft_ready.emit(CreatorServers.address_of(link.origin, path), link.origin, path, s.authorization())
	return r


## Builds and publishes. Saved-data warnings in the report stop it unless
## the person saw each of them already (`confirmed`, the warnings the sheet
## showed by Publish anyway); `replace` publishes over a newer revision.
func publish(confirmed: Array = [], replace := false) -> Dictionary:
	var r := await build()
	if not r.ok or not bool(report.get("ok", false)):
		return r
	for w in report.get("saved", []):
		if not confirmed.has(w):
			return {ok = false, error = "confirm", message = ""}
	var base := int(link.base)
	if replace:
		await refresh()
		base = int(space.get("live", base))
	_work(tr("Publishing…"))
	var p := await server(link.origin).publish(link.id, base)
	if not p.ok:
		conflict = p.error == "conflict"
		_fail(p)
		return p
	published = int(p.body.get("n", 0))
	link.base = published
	CreatorServers.set_link(projects.folder(project_id), link)
	await refresh()
	phase = Phase.PUBLISHED
	step = ""
	changed.emit()
	return p


## Makes revision `n` live again.
func rollback(n: int) -> Dictionary:
	_work(tr("Making revision %d live…") % n)
	var r := await server(link.origin).rollback(link.id, n)
	if r.ok:
		link.base = n
		CreatorServers.set_link(projects.folder(project_id), link)
		await refresh()
		_idle()
	else:
		_fail(r)
	return r


## The space's editors besides its creator (keys).
func set_editors(keys: Array) -> Dictionary:
	return await change_space(func(s: CreatorServer, id: String) -> Dictionary: return await s.set_editors(id, keys))


## Runs `change` (func(server, id) -> an answer), a setting of the space on
## its server, and reads the space again.
func change_space(change: Callable) -> Dictionary:
	_work(tr("Saving…"))
	var r: Dictionary = await change.call(server(link.origin), String(link.id))
	if r.ok:
		await refresh()
		_idle()
	else:
		_fail(r)
	return r


## The live revision's source as a new project (the conflict sheet's Open
## theirs): its id, or "".
func open_theirs() -> String:
	await refresh()
	var live := int(space.get("live", 0))
	if live <= 0:
		return ""
	_work(tr("Downloading their version…"))
	var r := await server(link.origin).source_zip(link.id, live)
	if not r.ok:
		_fail(r)
		return ""
	var title := tr("%s (theirs)") % String(space.get("title", ""))
	var id: String = await CreatorUpload.on_worker(self, CreatorZip.unpack.bind(projects, title, r.body))
	if id == "":
		_fail({error = "local", message = tr("That source couldn't be opened.")})
		return ""
	CreatorServers.set_link(projects.folder(id), {origin = link.origin, id = link.id, path = link.path, base = live})
	_idle()
	return id


func _on_progress(sent: int, total: int) -> void:
	progress = float(sent) / float(maxi(total, 1))
	step = tr("Uploading %s of %s…") % [String.humanize_size(sent), String.humanize_size(total)]
	changed.emit()


func _work(text: String) -> void:
	phase = Phase.WORKING
	step = text
	progress = -1.0
	failure = {}
	changed.emit()


func _idle() -> void:
	phase = Phase.IDLE
	step = ""
	changed.emit()


func _fail(r: Dictionary) -> void:
	phase = Phase.FAILED
	step = ""
	failure = {error = String(r.get("error", "")), message = String(r.get("message", ""))}
	changed.emit()
