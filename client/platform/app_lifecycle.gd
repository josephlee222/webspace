class_name AppLifecycle
extends Node
## The app going to the background and coming back (Android and iOS), as
## signals, so input, rooms and anything else that must react to it listen
## in one place (Android review A1: B1, B6). Desktop apps don't pause.

signal paused
signal resumed

var is_paused := false


func _init() -> void:
	name = "AppLifecycle"


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			set_paused(true)
		NOTIFICATION_APPLICATION_RESUMED:
			set_paused(false)


## Public so tests can play a pause.
func set_paused(on: bool) -> void:
	if on == is_paused:
		return
	is_paused = on
	if on:
		paused.emit()
	else:
		resumed.emit()
