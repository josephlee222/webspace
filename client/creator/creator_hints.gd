class_name CreatorHints
extends RefCounted
## The editor's words for what is going on: the hint line under the world for
## the tool in use, the save state and the triangle budget; and the camera and
## grid kept in voxspace.json's "editor" so a space opens where it was left.
## Kept apart from CreatorModel so the model stays about data and actions.


## The line under the world saying what the tool does now.
static func text(m: CreatorModel, touch: bool) -> String:
	var e := m.edit
	if m.edit.picking:
		return translate("Tap a cube to take its colour")
	if not e.pending.is_empty():
		var s := e.shape_size()
		return translate("Box: %d × %d × %d cubes · drag the round handles · tap Place") % [s.x, s.z, s.y]
	var hold := translate("hold, then drag") if touch else translate("drag")
	match m.tools.tool:
		CreatorTools.Tool.PIECES:
			return _pieces(m, touch, hold)
		CreatorTools.Tool.GAME:
			return _pieces(m, touch, hold) if m.tools.piece_tool.placing != "" or m.tools.piece_tool.selected != "" else ""
		CreatorTools.Tool.SELECT:
			return _select(m, touch, hold)
	if e.locked.has(e.layer):
		return translate("This layer is locked")
	if m.tools.tool == CreatorTools.Tool.STAMPS:
		if m.tools.stamp_name == "":
			return translate("Choose a stamp")
		return translate("Tap to place the stamp · R turns it") if touch else translate("Click to place the stamp · R turns it")
	if m.tools.tool == CreatorTools.Tool.PAINT:
		return translate("Tap a cube to recolour every cube of its colour") if e.paint == CreatorEdit.Paint.REPLACE \
			else (translate("Tap or drag over cubes to paint them") if touch else translate("Click or drag over cubes to paint them"))
	match e.shape:
		CreatorEdit.Shape.BOX:
			return translate("Box: %s corner to corner") % hold
		CreatorEdit.Shape.LINE:
			return translate("Line: %s from end to end") % hold
		CreatorEdit.Shape.SPHERE:
			return translate("Sphere: %s out from the middle") % hold
		CreatorEdit.Shape.FILL:
			return translate("Fill: tap a flat area") if touch else translate("Fill: click a flat area")
		CreatorEdit.Shape.EXTRUDE:
			return translate("Extrude: %s a face out or in") % hold
	if e.erase:
		return translate("Tap to remove · %s to remove more") % hold if touch else translate("Click to remove · drag to remove more")
	return translate("Tap to place · %s to paint · drag to turn") % hold if touch else \
		translate("Click to place · drag to paint · right-click removes")


static func _pieces(m: CreatorModel, touch: bool, hold: String) -> String:
	var placing := m.tools.piece_tool.placing
	if placing != "":
		var title := translate(String(CreatorLibrary.shared().template(placing).get("title", placing)))
		return translate("Tap where the %s goes") % title.to_lower() if touch else translate("Click where the %s goes") % title.to_lower()
	if m.tools.piece_tool.selected != "":
		return translate("%s the piece to move it · R turns it") % _first_up(hold)
	return translate("Tap a piece to change it, or add one") if touch else translate("Click a piece to change it, or add one")


static func _select(m: CreatorModel, touch: bool, hold: String) -> String:
	if m.tools.piece_tool.selected != "":
		return translate("%s the piece to move it · R turns it") % _first_up(hold)
	if m.tools.select.has_selection():
		var s := m.tools.select.size()
		return translate("%d × %d × %d cubes · %s them to move · R turns") % [s.x, s.z, s.y, hold]
	return translate("%s across cubes to select them, or tap a piece") % _first_up(hold) if touch else \
		translate("Drag across cubes to select them, or click a piece")


## "hold, then drag" -> "Hold, then drag" (String.capitalize would make
## every word a capital).
static func _first_up(s: String) -> String:
	return s.left(1).to_upper() + s.substr(1)


## Stand-in players for Try a round: enough to start one with the creator,
## and at least two, so there is somebody to play against.
static func stand_ins(m: CreatorModel) -> int:
	return clampi(int(m.tools.game.value("round.players")) - 1, 2, Contract.MAX_STAND_INS)


static func saved_text(m: CreatorModel) -> String:
	match m.project.saved:
		CreatorProject.Saved.SAVING:
			return translate("Saving…")
		CreatorProject.Saved.UNSAVED:
			return translate("Not saved yet")
		CreatorProject.Saved.FAILED:
			return translate("Couldn't save")
	return translate("Saved on this device")


## "61k of 160k triangles".
static func budget_text(m: CreatorModel, short := false) -> String:
	if short:
		return compact(m.project.triangles)
	return translate("%s of %s triangles") % [compact(m.project.triangles), compact(m.project.budget)]


## 0..1+ of the budget used.
static func budget_used(m: CreatorModel) -> float:
	return float(m.project.triangles) / float(maxi(m.project.budget, 1))


static func compact(n: int) -> String:
	if n >= 10000:
		return "%dk" % roundi(n / 1000.0)
	if n >= 1000:
		return "%.1fk" % (n / 1000.0)
	return str(n)


## Keeps the camera, the grid height and the layer in the source's
## "editor" (only when they changed, so opening and closing writes nothing).
static func remember_view(source: CreatorSource, cam: CreatorCamera, grid: float, layer: int) -> void:
	var ed: Dictionary = (source.doc.get("editor", {}) as Dictionary).duplicate() if source.doc.get("editor") is Dictionary else {}
	var now := {"camera": {"focus": [snappedf(cam.focus.x, 0.01), snappedf(cam.focus.y, 0.01), snappedf(cam.focus.z, 0.01)],
		"yaw": snappedf(rad_to_deg(cam.yaw), 0.1), "pitch": snappedf(rad_to_deg(cam.pitch), 0.1),
		"distance": snappedf(cam.distance, 0.01)}, "grid": grid, "layer": layer}
	var changed := false
	for k: String in now:
		if str(ed.get(k)) != str(now[k]):
			ed[k] = now[k]
			changed = true
	if changed:
		source.doc["editor"] = ed
		source.note_doc()


## tr() for static functions (the string lint and messages.pot see it).
static func translate(s: String) -> String:
	return TranslationServer.translate(s)
