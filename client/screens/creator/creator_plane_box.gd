class_name CreatorPlaneBox
extends WorldPanel
## The height of the editor's grid, with a button up and down, at the right of
## the world.

const BUTTON_DP := 40.0

var label: Label


func _init(tools: CreatorTools) -> void:
	super()
	name = "Plane"
	var up := IconButton.make(&"chevron-up", B.shortcut_tip(tr("Raise the grid"), "Page Up"), tools.step_plane.bind(1))
	var down := IconButton.make(&"chevron-down", B.shortcut_tip(tr("Lower the grid"), "Page Down"), tools.step_plane.bind(-1))
	for b: IconButton in [up, down]:
		b.size_dp = BUTTON_DP
	label = B.data(Text.caption("")) as Label
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	add_child(B.vbox(&"xxs", [up, label, down]))


func show_height(metres: float) -> void:
	label.text = tr("%s m") % Text.number(metres, 3)
