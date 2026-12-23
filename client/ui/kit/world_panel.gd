class_name WorldPanel
extends PanelContainer
## A dark pill over the 3D world for controls: tool bars, palettes, steppers.
## The scrim is the same in every theme, since the world behind it is, so
## everything inside takes the dark theme too (Ui.world_theme()): the light
## theme's dark icons would vanish on it. Controls that draw themselves read
## their colours with get_theme_color(name, &"Palette") to follow it.
## ScrimChip is the one with a line of text.
##
##     WorldPanel.around(B.vbox(&"xxs", [up, label, down]))


static func around(content: Control) -> WorldPanel:
	var p := WorldPanel.new()
	p.add_child(content)
	return p


## Holds more than one row: rounded corners, since a pill's half circles would
## cut into them.
var tall := false:
	set(v):
		tall = v
		theme_type_variation = &"ScrimBox" if v else &"ScrimChip"


func _init() -> void:
	theme_type_variation = &"ScrimChip"
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	# Also after a new colour scheme or accent: Ui rescales the theme then too.
	Bind.on(self, Ui.scale_changed, _retheme)


func _enter_tree() -> void:
	theme = Ui.world_theme()


func _retheme(_scale: float) -> void:
	theme = Ui.world_theme()
