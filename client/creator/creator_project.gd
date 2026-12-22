class_name CreatorProject
extends RefCounted
## The editor's open project (docs/creating.md): its source (CreatorSource:
## voxspace.json and a WebspaceVoxelWorld), saving and the local checks.
##
## Loading and saving run on WorkerThreadPool tasks (rule 4). tick() each
## frame takes their results, saves when CreatorSource says it is time, and
## runs the checks again after a change.

## Something a view shows changed.
signal changed
## The source is in: `source` is set and state is READY.
signal opened

enum State { CLOSED, LOADING, READY, FAILED }
enum Saved { SAVED, UNSAVED, SAVING, FAILED }

## Seconds between check runs while something changes.
const CHECK_EVERY := 0.5

var projects := CreatorProjects.new()
var id := ""
var title := ""
var state := State.CLOSED
var error := ""
var source: CreatorSource
var saved := Saved.SAVED
var problems: Array[Dictionary] = []
var triangles := 0
var budget := Contract.DEFAULT_SPACE_TRIANGLES

var _load_task := -1
var _loaded: CreatorSource
var _save_task := -1
var _save_error := ""
var _check_wait := 0.0
var _checks_dirty := true


## Opens project `project_id`: the source loads on a worker; state LOADING
## until tick() sees it. Close the last one first.
func open(project_id: String) -> void:
	id = project_id
	title = String(projects.meta(id).get("title", ""))
	state = State.LOADING
	error = ""
	var dir := projects.source_dir(id)
	_load_task = WorkerThreadPool.add_task(func() -> void: _loaded = CreatorSource.open(dir), false, "Creator open")
	changed.emit()


## Saves (waiting for it: leaving must not lose cubes) and lets go.
func close() -> void:
	if _load_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_load_task)
		_load_task = -1
		_loaded = null
	_wait_save()
	if state == State.READY:
		var e := source.save_now()
		if e != "":
			push_warning("creator: could not save %s: %s" % [id, e])
		projects.touch(id)
	source = null
	state = State.CLOSED
	problems = []
	changed.emit()


## Each frame: loading and saving results, autosave, checks. `stage` counts
## the triangles (null in tests without a world).
func tick(delta: float, stage: CreatorStage) -> void:
	if _load_task >= 0 and WorkerThreadPool.is_task_completed(_load_task):
		WorkerThreadPool.wait_for_task_completion(_load_task)
		_load_task = -1
		_ready(_loaded)
		_loaded = null
	if state != State.READY:
		return
	if _save_task >= 0 and WorkerThreadPool.is_task_completed(_save_task):
		_wait_save()
		saved = Saved.FAILED if _save_error != "" else (Saved.UNSAVED if source.has_changes() else Saved.SAVED)
		if _save_error == "":
			projects.touch(id)
		changed.emit()
	if _save_task < 0 and source.autosave_due():
		save()
	_check_wait -= delta
	if stage and stage.triangles() != triangles:
		triangles = stage.triangles()
		_checks_dirty = true
	if _checks_dirty and _check_wait <= 0.0 and not (stage and stage.busy()):
		_check_wait = CHECK_EVERY
		_checks_dirty = false
		problems = CreatorChecks.run(source.doc, source.world, triangles)
		changed.emit()


func _ready(src: CreatorSource) -> void:
	if src == null or src.error != "":
		state = State.FAILED
		error = src.error if src else "could not open the space"
	else:
		source = src
		state = State.READY
		saved = Saved.SAVED
		budget = CreatorChecks.budget(src.doc)
		_checks_dirty = true
		_check_wait = 0.0
		opened.emit()
	changed.emit()


## Starts a save on a worker (autosave, or the view asks).
func save() -> void:
	if source == null or _save_task >= 0:
		return
	var s := source.take_save()
	if s.is_empty():
		saved = Saved.SAVED
	else:
		saved = Saved.SAVING
		_save_task = WorkerThreadPool.add_task(func() -> void: _save_error = CreatorSource.write(s), false, "Creator save")
	changed.emit()


## Saves at once (Test and Publish upload what is on disk): "" or why not.
func save_now() -> String:
	_wait_save()
	var e := source.save_now() if source else "no space open"
	saved = Saved.SAVED if e == "" else Saved.FAILED
	changed.emit()
	return e


func _wait_save() -> void:
	if _save_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_save_task)
		_save_task = -1


## Cubes or colours of layer `i` changed.
func edited_layer(i: int) -> void:
	source.note_edit(i)
	_edited()


## Any layer may have changed (an undo step, layers renumbered); unchanged
## files write the same bytes.
func edited_layers() -> void:
	for i in source.world.layer_count():
		source.note_edit(i)
	_edited()


## voxspace.json changed (`source.doc`).
func edited_doc() -> void:
	source.note_doc()
	_edited()


func _edited() -> void:
	saved = Saved.UNSAVED
	_checks_dirty = true
	changed.emit()


func rename(new_title: String) -> void:
	var t := CreatorProjects.clean_title(new_title)
	if t == "" or source == null or t == title:
		return
	title = t
	projects.rename(id, t)
	set_manifest("title", t)


## Sets one of the space's own settings (voxspace.json's "manifest").
func set_manifest(key: String, value: Variant) -> void:
	var manifest: Dictionary = source.doc.get("manifest", {})
	manifest[key] = value
	source.doc["manifest"] = manifest
	edited_doc()
