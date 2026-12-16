class_name Spinner
extends ProgressRing
## An indeterminate ProgressRing (K2): "working on it", for waits with no
## known length (finding a space, joining a room).


func _init() -> void:
	super()
	size_dp = 24.0
	indeterminate = true
