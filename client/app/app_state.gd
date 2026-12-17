extends Node
## App-wide state that screens read, registered as the `AppState` autoload
## (UI structure plan, S1). Main writes it; screen models read it and
## listen to `changed` instead of asking main.

signal changed

## A space is open and shown (not the start page).
var in_space := false:
	set(value):
		if value != in_space:
			in_space = value
			changed.emit()
