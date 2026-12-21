class_name SectionHeader
extends HBoxContainer
## A section's heading row (0.4.0 M26.27, K10): its title, a count line
## under it ("12 spaces · 3 people here", cut with "…" first on a narrow
## page), then what sits at the end: one text action with a chevron ("See
## all ›") and any other controls (add_trailing). The start page's
## sections and B.section use it, so every section reads the same way.
##
##     var head := SectionHeader.make("Recent", "", "See all", open_all)
##     head.count_line = tr("%d spaces") % n

var title_label: Label
## Under the title; hidden while empty.
var count_label: Label
## The text action, null without one.
var action_button: Button
## Holds controls before the action (an icon button, a filled button).
var trailing: HBoxContainer
var _on_action := Callable()

var count_line: String:
	get:
		return count_label.text
	set(v):
		count_label.text = v
		count_label.visible = v != ""


## `title` is translated (a section's name); `role` is a text role
## (UiTokens.TEXT_ROLES): heading for page sections, caption for the small
## headings of settings groups (B.section).
static func make(title: String, count_line_ := "", action := "", on_action := Callable(),
		role := &"heading") -> SectionHeader:
	var h := SectionHeader.new()
	Text.style(h.title_label, role)
	h.title_label.text = title
	h.count_line = count_line_
	if action != "":
		h.set_action(action, on_action)
	return h


func _init() -> void:
	name = "SectionHeader"
	title_label = B.named(Text.make("", &"heading"), "Title") as Label
	count_label = B.named(Text.line("", &"caption"), "Count") as Label
	count_label.visible = false
	var lines := B.expand(B.vbox(&"none", [title_label, count_label]))
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	trailing = B.named(B.hbox(&"xs"), "Trailing") as HBoxContainer
	B.add(self, [lines, trailing])


## The one text action at the end, with a chevron after its words.
func set_action(text: String, on_action: Callable) -> Button:
	_on_action = on_action
	if action_button == null:
		action_button = B.named(B.button("", &"plain", _act, &"accent"), "Action") as Button
		action_button.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		action_button.focus_mode = Control.FOCUS_ALL
		add_child(action_button)
	action_button.text = text
	action_button.icon = Ui.icon(&"chevron-right", 18)
	return action_button


func _act() -> void:
	if _on_action.is_valid():
		_on_action.call()


## Adds a control before the action (the start page's History button).
func add_trailing(c: Control) -> Control:
	trailing.add_child(B.align(c, &"end", &"center"))
	return c
