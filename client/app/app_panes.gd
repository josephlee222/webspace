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
## The reopen pill (a table, so the icon check sees it).
const PILL := {"icon": &"presentation"}
const PILL_DP := 56.0
## The button a personal pane's close sends to the room (docs/panes.md).
const CLOSE_BUTTON := "close"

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


## How far beyond its reach the avatar is from `pane`: 0 within it, INF
## when the pane has no reach (no NPC, no focus distance) or there is no
## avatar. Reach is the NPC's talk range for a conversation, else the
## pane's focus distance to its nearest surface.
func _away_from(pane: String) -> float:
	var avatar: Node3D = app.avatar
	if avatar == null or logic.def == null:
		return INF
	var e: Dictionary = logic.def.panes.get(pane, {})
	var npc: String = e.get("npc", "")
	if e.get("style", "") == "dialogue" and logic.def.npcs.has(npc) and logic.npcs.avatars.has(npc):
		var a: Node3D = logic.npcs.avatars[npc]
		return maxf(avatar.global_position.distance_to(a.global_position) - float(logic.def.npcs[npc].range), 0.0)
	var focus: float = e.get("focus", 0.0)
	if focus <= 0.0:
		return INF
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
			open(pane)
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
	var pane := sheet.pane()
	if pane != "" and logic.personal_panes().has(pane) and model(pane).is_visible():
		model(pane).press(CLOSE_BUTTON)


func _reopen() -> void:
	var now := logic.personal_panes()
	if not now.is_empty():
		open(now[0])


func _update_pill() -> void:
	var waiting := logic.personal_panes()
	pill.visible = not waiting.is_empty() and not sheet.is_open()
	if pill.visible:
		var m := model(waiting[0])
		m.begin()
		var t := m.title()
		pill.text = t if t != "" else m.name.capitalize()


func _server_ms() -> int:
	var room: Object = app.presence.room if app.presence else null
	if room and room.has_method(&"get_server_time_ms"):
		var t: int = room.get_server_time_ms()
		if t > 0:
			return t
	return int(Time.get_unix_time_from_system() * 1000.0)


func _note(text: String) -> void:
	Snackbar.from_source(space_name.call() if space_name.is_valid() else "", tr(text))
