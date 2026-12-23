class_name CreatorRequests
extends RefCounted
## How many people ask to remix each of this person's spaces, for the start
## page. Only servers of spaces that take requests are asked (the project's
## link says so), each at most once every EVERY_S.

signal counted

const EVERY_S := 300.0

## Project id -> open requests, where there are any.
var counts := {}
var _asked := {}  # origin -> when, in seconds of ticks


## Asks the servers of `projects` that are due. `server_for`: func(origin) ->
## CreatorServer.
func check(projects: CreatorProjects, server_for: Callable) -> void:
	var by_origin := {}
	for m in projects.list():
		var l := CreatorServers.link(projects.folder(m.id))
		if bool(l.get("asks", false)):
			by_origin.get_or_add(l.origin, {})[l.id] = m.id
	var now := Time.get_ticks_msec() / 1000.0
	for origin: String in by_origin:
		if now - float(_asked.get(origin, -EVERY_S)) < EVERY_S:
			continue
		_asked[origin] = now
		var r: Dictionary = await (server_for.call(origin) as CreatorServer).me()
		if r.ok and r.body is Dictionary:
			for s: Variant in r.body.get("spaces", []):
				if s is Dictionary and by_origin[origin].has(s.get("id")):
					note(by_origin[origin][s.id], ((s.get("remix", {}) as Dictionary).get("asks", []) as Array).size())


## `n` people ask to remix the space of project `id`.
func note(id: String, n: int) -> void:
	if int(counts.get(id, 0)) == n:
		return
	counts[id] = n
	if n == 0:
		counts.erase(id)
	counted.emit()
