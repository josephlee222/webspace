extends Node
## App-wide state that screens and HUD views read, registered as the
## `AppState` autoload (UI structure plan, S1, S4). The app writes it;
## models and views listen instead of being told by the app.

signal changed
## The phone layout turned on or off (HudLayout decides; S4).
signal compact_changed(on: bool)

## A space is open and shown (not the start page).
var in_space := false:
	set(value):
		if value != in_space:
			in_space = value
			changed.emit()

## The phone layout (Ui.is_compact: short side under 600 dp) is in use.
var compact := false:
	set(value):
		if value != compact:
			compact = value
			compact_changed.emit(value)
			changed.emit()


## Back to start-up values (the app does this on exit, so tests start clean).
func reset() -> void:
	in_space = false
	compact = false
