class_name ScreenModel
extends RefCounted
## A screen's data and actions (UI structure plan, S1). The view reads it
## and calls its methods; it never reaches into services itself. Models
## outlive their views (Router.trim() frees closed views, not models), so
## state like a search query survives a low-memory trim.
##
## Call notify_changed() after any change: views listening to `changed`
## refresh once per frame, however many changes came in that frame.

signal changed

var _pending := false


func notify_changed() -> void:
	if _pending:
		return
	_pending = true
	_flush.call_deferred()


## Sends a pending `changed` now (tests, and views that must refresh before
## the next frame).
func flush() -> void:
	if _pending:
		_flush()


func _flush() -> void:
	if not _pending:
		return
	_pending = false
	changed.emit()
