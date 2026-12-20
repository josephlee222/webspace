class_name AppPanes
extends Node
## The space's 2D panes in the app (v0.2 M11-A): a PaneModel per pane, a
## PaneDocumentView on every surface in the world (SpacePanes) and the
## PaneSheet that shows one up close:
##
## - a tap or click on a pane (AppLogic asks tap() after the interactables),
##   or walking within its `focus` metres, opens it in the sheet;
## - a personal pane (shown to this visitor alone) opens by itself; closed,
##   it waits behind a pill above the thumb buttons until the room hides it.
##   Closing it presses its CLOSE_BUTTON (v0.3.1): a rule that hides the
##   pane then also takes the pill away, so a pane needs no Close button;
## - v0.4.0 R.20: a personal pane belongs where it opened (its NPC, its
##   surfaces, or the spot the visitor stood on). The pill shows only while
##   they are near it, named after the NPC or the pane, and walking or
##   teleporting away presses CLOSE_BUTTON once, as closing the sheet does;
## - v0.4.0 R.25, tap to read: every world pane within READ_M (or its
##   focus distance) is something to press, its title (InteractModel
##   asks readable()); pressing opens it here, buttons included. The pane
##   in the world doesn't change, so spaces need nothing new;
## - a press the room can't hear shows why, as a snackbar;
## - a conversation with an NPC, or a pane opened by walking up to it,
##   closes once you walk or teleport away (v0.3.1): past the NPC's talk
##   range, or the pane's focus, plus AWAY_SLACK_M.
##
## `app` is the App node: this reads its parts (effects, hud, avatar...).

## Walking away this much past a pane's focus distance before it opens
## again on the way back.
const FOCUS_SLACK_M := 1.0
## How far past its reach an open pane follows you before it closes.
const AWAY_SLACK_M := 2.0
## The reopen pill's icon, and a conversation's (a table, so the icon
## check sees them).
const PILL := {"icon": &"presentation", "talk": &"message-circle"}
const PILL_DP := 48.0
## A personal pane with no NPC and no surface belongs to where the visitor
## stood when it opened: it counts as near within this many metres.
const SPOT_REACH_M := 4.0
## The button a personal pane's close sends to the room (docs/panes.md).
const CLOSE_BUTTON := "close"
## A world pane this near (metres, to its surface) offers Read.
const READ_M := 4.0

var app: Node
var panes: SpacePanes
var logic: SpaceLogic
var sheet: PaneSheet
## pane -> PaneModel
var models := {}
## The personal pane's reopen pill (above the thumb buttons).
var pill: RoundButton

## func() -> String: the space's name, as its notices are labelled (AppLogic).
var space_name: Callable

var _near := {}  # pane -> true while within focus (opened once per approach)
var _close_away := ""  # the open pane that closes when you walk away, or ""
var _personal_seen := PackedStringArray()
var _spots := {}  # personal pane -> where the avatar stood when it opened
var _closed := {}  # personal pane -> true once the room heard its close


func _init(owner_app: Node) -> void:
	app = owner_app
	name = "AppPanes"


func build() -> void:
	panes = app.effects.panes
	logic = app.effects.logic
	sheet = PaneSheet.new()
	app.ui.add_child(sheet)
	sheet.note_requested.connect(_note)
	sheet.visibility_changed.connect(_update_pill)
	sheet.closed.connect(_on_sheet_closed)
	pill = B.named(RoundButton.pill(PILL.icon, "Open", PILL_DP, _reopen), "PanePill")
	pill.visible = false
	(app.hud as HudLayout).register_above_thumb(pill)
	panes.surface_added.connect(_on_surface)
	panes.document_ready.connect(_on_document)
	panes.image_loaded.connect(func(_path: String) -> void: _refresh_all())
	panes.cleared.connect(_on_cleared)
	panes.ticked.connect(_check_focus)
	logic.panes_changed.connect(func(_names: PackedStringArray) -> void: _refresh_all())
	logic.changed.connect(_refresh_all)
	logic.npcs.portrait_ready.connect(func(_npc: String) -> void: _refresh_all())


## The model of `pane` (made on first use).
func model(pane: String) -> PaneModel:
	if not models.has(pane):
		var m := PaneModel.make(pane, logic)
		m.images = panes.image
		m.clock = _server_ms
		var doc: Dictionary = panes.documents.get(pane, {})
		if not doc.is_empty():
			m.set_document(doc.document, doc.problem)
		models[pane] = m
	return models[pane]


## Opens `pane` in the sheet.
func open(pane: String) -> void:
	var m := model(pane)
	var mouse: MouseLook = app.mouse_look
	if mouse.captured:
		mouse.release()  # the sheet's buttons need the pointer
	sheet.show_model(m)
	if not sheet.is_open():
		sheet.open()
	# Opened up close (talking, walking up): it closes when you leave. One
	# tapped from across the room stays.
	_close_away = pane if _away_from(pane) == 0.0 else ""
	_update_pill()


## World panes to read from `at` (v0.4.0 R.25), nearest surface first:
## shown, drawn in the world, within READ_M (or the pane's focus, if
## farther) and not open already. Each {name, at, dist, prompt}.
func readable(at: Vector3) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if logic.def == null:
		return out
	for pane: String in panes.pane_names():
		if (sheet.is_open() and sheet.pane() == pane) or not model(pane).is_visible():
			continue
		var reach := maxf(READ_M, float(logic.def.panes.get(pane, {}).get("focus", 0.0)))
		var near: PaneSurface = null
		var d := INF
		for surface in panes.surfaces_of(pane):
			var sd := at.distance_to(surface.global_position)
			if sd < d:
				d = sd
				near = surface
		if near and d <= reach:
			out.append({name = pane, at = near.global_position, dist = d, prompt = _read_prompt(pane)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.dist < b.dist)
	return out


## The pill names what is there (its title, v0.4.0 device session 1: no
## "Read" in front, the hand icon says it opens); untitled: "Open".
func _read_prompt(pane: String) -> String:
	var t := model(pane).title()
	return t if t != "" else tr("Open")


## How far beyond its reach the avatar is from `pane`: 0 within it, INF
## when there is no avatar or pane. Reach is the NPC's talk range for a
## conversation, else the pane's focus distance (at least READ_M) to its
## nearest surface.
func _away_from(pane: String) -> float:
	var avatar: Node3D = app.avatar
	if avatar == null or logic.def == null:
		return INF
	var e: Dictionary = logic.def.panes.get(pane, {})
	var npc: String = e.get("npc", "")
	if e.get("style", "") == "dialogue" and logic.def.npcs.has(npc) and logic.npcs.avatars.has(npc):
		var a: Node3D = logic.npcs.avatars[npc]
		return maxf(avatar.global_position.distance_to(a.global_position) - float(logic.def.npcs[npc].range), 0.0)
	if not e.has("document"):
		return INF
	var focus := maxf(float(e.get("focus", 0.0)), READ_M)  # one opened to read closes as you leave too
	var d := INF
	for s in panes.surfaces_of(pane):
		d = minf(d, avatar.global_position.distance_to(s.global_position))
	return maxf(d - focus, 0.0)


func _check_away() -> void:
	if _close_away == "" or not sheet.is_open() or sheet.pane() != _close_away:
		_close_away = ""
		return
	if _away_from(_close_away) > AWAY_SLACK_M:
		_close_away = ""
		sheet.close()
		_update_pill()


## A tap or click at `at` (screen): opens the pane under it. False when
## there is none.
func tap(at: Vector2) -> bool:
	var cam := app.get_viewport().get_camera_3d() as Camera3D
	if cam == null:
		return false
	var s := panes.hit(cam.project_ray_origin(at), cam.project_ray_normal(at))
	if s == null or not model(s.pane).is_visible():
		return false
	open(s.pane)
	return true


func _on_surface(s: PaneSurface) -> void:
	var m := model(s.pane)
	var view := PaneDocumentView.make(m)
	s.set_content(view)
	s.follow(m.changed, m.is_visible)
	s.ticked.connect(_on_tick.bind(s, view))


func _on_tick(s: PaneSurface, view: PaneDocumentView) -> void:
	if view.ticks():
		view.tick()
		s.request_update()


func _on_document(pane: String, doc: Dictionary, problem: String) -> void:
	model(pane).set_document(doc, problem)


func _on_cleared() -> void:
	models.clear()
	_near.clear()
	_spots.clear()
	_closed.clear()
	_personal_seen = PackedStringArray()
	if sheet.is_open():
		sheet.close()
	sheet.clear()
	_update_pill()


func _refresh_all() -> void:
	for m: PaneModel in models.values():
		m.refresh()
	_check_personal()


## A personal pane that appears opens itself; one the room hides closes.
func _check_personal() -> void:
	var now := logic.personal_panes()
	for pane in now:
		if not _personal_seen.has(pane):
			_closed.erase(pane)
			var avatar: Node3D = app.avatar
			if avatar:
				_spots[pane] = avatar.global_position
			open(pane)
	for pane: String in _spots.keys():
		if not now.has(pane):
			_spots.erase(pane)
			_closed.erase(pane)
	var shown := sheet.pane()
	if shown != "" and sheet.is_open() and _personal_seen.has(shown) and not now.has(shown) \
			and not model(shown).is_visible():
		sheet.close()
	_personal_seen = now
	_update_pill()


## Walking up to a pane with a focus distance opens it, once per approach;
## walking away closes it again (_check_away).
func _check_focus() -> void:
	_check_away()
	_check_personal_reach()
	var avatar: Node3D = app.avatar
	if avatar == null or logic.def == null:
		return
	for pane: String in panes.pane_names():
		var focus: float = logic.def.panes.get(pane, {}).get("focus", 0.0)
		if focus <= 0.0 or not model(pane).is_visible():
			continue
		var d := INF
		for s in panes.surfaces_of(pane):
			d = minf(d, avatar.global_position.distance_to(s.global_position))
		if d <= focus and not _near.has(pane):
			_near[pane] = true
			open(pane)
		elif d > focus + FOCUS_SLACK_M:
			_near.erase(pane)


## The visitor closed the sheet (X, a swipe, Back, walking away): a
## personal pane the room still shows hears its close button. One the room
## hid itself is already gone and hears nothing.
func _on_sheet_closed() -> void:
	_send_close(sheet.pane())
	_update_pill()


## Tells the room the visitor is done with personal pane `pane` (its
## CLOSE_BUTTON), once per showing.
func _send_close(pane: String) -> void:
	if pane == "" or _closed.has(pane) or not logic.personal_panes().has(pane) or not model(pane).is_visible():
		return
	_closed[pane] = true
	model(pane).press(CLOSE_BUTTON)


## How far past its reach the visitor is from personal pane `pane`: its
## NPC or surfaces (as _away_from), else the spot where it opened.
func _personal_away(pane: String) -> float:
	var d := _away_from(pane)
	if d < INF:
		return d
	var avatar: Node3D = app.avatar
	if avatar == null or not _spots.has(pane):
		return 0.0  # nothing to measure from: it stays reachable
	return maxf(avatar.global_position.distance_to(_spots[pane]) - SPOT_REACH_M, 0.0)


## Walking or teleporting away from a personal pane ends it: the sheet
## closes (which sends close) or, already closed, the room hears close.
func _check_personal_reach() -> void:
	if logic == null or logic.def == null:
		return
	for pane in logic.personal_panes():
		if _personal_away(pane) <= AWAY_SLACK_M:
			continue
		if sheet.is_open() and sheet.pane() == pane:
			sheet.close()
		else:
			_send_close(pane)
	_update_pill()


## The personal pane the pill reopens: the first one the visitor is near,
## or "".
func _waiting() -> String:
	for pane in logic.personal_panes():
		if _personal_away(pane) <= AWAY_SLACK_M:
			return pane
	return ""


func _reopen() -> void:
	var pane := _waiting()
	if pane != "":
		open(pane)


## The pill: a personal pane waits nearby and its sheet is closed. It is
## named after who you were talking to, else the pane's title.
func _update_pill() -> void:
	var pane := _waiting() if logic else ""
	pill.visible = pane != "" and not sheet.is_open()
	if not pill.visible:
		return
	var m := model(pane)
	m.begin()
	var who := m.speaker() if m.style == "dialogue" else ""
	var t := who if who != "" else m.title()
	pill.text = t if t != "" else m.name.capitalize()
	pill.icon_name = PILL.talk if who != "" else PILL.icon


func _server_ms() -> int:
	var room: Object = app.presence.room if app.presence else null
	if room and room.has_method(&"get_server_time_ms"):
		var t: int = room.get_server_time_ms()
		if t > 0:
			return t
	return int(Time.get_unix_time_from_system() * 1000.0)


func _note(text: String) -> void:
	Snackbar.from_source(space_name.call() if space_name.is_valid() else "", tr(text))
