class_name RoomModel
extends ScreenModel
## The room problem RoomNotice shows (plan M6.16; split out in S5): which
## problem, its catalogue texts and actions, and the reconnect countdown.
## It wraps a PresenceSync so the view never touches the room.
##
## Changes are sent at once (flush): a problem shows in the frame it comes.

signal home_requested

var presence: PresenceSync
## The problem shown (PresenceSync.problem kinds), "" when none.
var kind := ""
## ErrorCatalog.describe() for `kind`: title, text, icon, tone, actions.
var info := {}
## Seconds until the automatic rejoin while the connection is lost.
var countdown := 0.0

var _title := ""
var _host := ""


func attach(p: PresenceSync) -> void:
	presence = p
	p.problem.connect(set_problem)
	if p.runtime:
		p.runtime.loaded.connect(func(url: String, manifest: Dictionary, _r: Node3D, _s: Transform3D, _i: SpaceInfo) -> void:
			_title = String(manifest.get("title", ""))
			_host = url
			clear())


## Shows `problem_kind` with the server's `message`; "ok" clears it.
func set_problem(problem_kind: String, message: String) -> void:
	if problem_kind == "ok":
		clear()
		return
	kind = problem_kind
	info = ErrorCatalog.describe(problem_kind, _host, message, {"title": _title})
	countdown = PresenceSync.REJOIN_AFTER_S if lost() else 0.0
	_send()


func clear() -> void:
	kind = ""
	info = {}
	countdown = 0.0
	_send()


## The connection is lost and rejoining by itself (banner, not card).
func lost() -> bool:
	return kind == "connection_lost"


## Counts the rejoin down by `delta` seconds.
func tick(delta: float) -> void:
	countdown = maxf(countdown - delta, 0.0)


func banner_text() -> String:
	if countdown > 0.0:
		return tr("Connection lost · reconnecting in %d s") % ceili(countdown)
	return "Connection lost · reconnecting…"


## Runs the card's or banner's action `id`; `password` for enter_password.
func run(id: String, password := "") -> void:
	match id:
		"retry_now":
			clear()
			if presence:
				presence.rejoin()
		"enter_password":
			if presence and password != "":
				presence.submit_password(password)
				clear()
		"explore_alone", "leave":
			if presence:
				presence.leave()
			clear()
			if id == "leave":
				home_requested.emit()
		"keep_exploring":
			clear()
		"update":
			OS.shell_open(ErrorCatalog.UPDATE_URL)
			clear()
		"start_page":
			clear()
			home_requested.emit()


func _send() -> void:
	notify_changed()
	flush()
