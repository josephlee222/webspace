class_name Popover
extends Overlay
## A panel of any content anchored to the button that opened it (v0.2
## M7-A): the site panel under the address bar's lock. On desktop it sits
## next to the button and closes on a click outside, Esc or Back; on phones
## it is an action sheet along the bottom, like Menu. Menu is the same idea
## for a list of actions; use Popover when the content is not a list.
##
##     var box := B.vbox(&"", [SheetHeader.make("Connection is not secure"), ...])
##     Popover.show_at(lock_button, box)

## The panel's main column; `content` goes in it.
var column: VBoxContainer


## Opens `content` next to `at` (an action sheet on phones); `width_dp` is
## the desktop width.
static func show_at(at: Control, content: Control, width_dp := 360.0) -> Popover:
	var p := Popover.make(content, width_dp)
	p.open_at(at)
	return p


static func make(content: Control, width_dp := 360.0) -> Popover:
	var p := Popover.new()
	p.desktop_width = width_dp
	if content:
		p.column.add_child(content)
	return p


func _init() -> void:
	super()
	name = "Popover"
	layer = 4  # UiStack.Layer.MENU
	desktop_style = &"PopoverPanel"
	column = VBoxContainer.new()
	column.name = "Column"
	edge_inset.add_child(column)
