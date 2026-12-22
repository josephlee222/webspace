class_name CheckRow
extends HBoxContainer
## One line of a checklist: a tick or a cross, what was checked and its value,
## as in the avatar import screen's budget:
##
##     CheckRow.make("Triangles", "23 400 of 32 000", true)
##
## A failed line shows its cross and value in the danger colour, so the
## state never rests on the icon's colour alone. A status line, not a
## setting: not a FieldRow (no control, 32 dp, not a touch target).

const ICON_DP := 20.0
const ROW_DP := 32.0
const ICONS := {"Ok": &"circle-check", "Failed": &"circle-x"}

var icon: TextureRect
var label: Label
var value_label: Label
var ok := true:
	set(v):
		ok = v
		_recolor()


static func make(label_text: String, value: String, ok_ := true) -> CheckRow:
	var r := CheckRow.new()
	r.label.text = label_text
	r.value_label.text = value
	r.ok = ok_
	r.accessibility_name = "%s: %s" % [label_text, value]
	return r


func _init() -> void:
	custom_minimum_size.y = Ui.dp(ROW_DP)
	icon = TextureRect.new()
	icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	label = Text.wrapped("")  # a long name takes a second line, the value never does
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label = Text.muted("")
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	B.add(self, [icon, label, value_label])


func _ready() -> void:
	Ui.colors_changed.connect(_recolor)
	Ui.scale_changed.connect(func(_s: float) -> void: _recolor())
	_recolor()


func _recolor() -> void:
	if icon == null:
		return
	var tone := &"good" if ok else &"danger"
	icon.texture = Ui.icon(ICONS["Ok" if ok else "Failed"], ICON_DP, Ui.tone(tone, &"fill"))
	Text.style(value_label, &"small", &"neutral" if ok else &"danger")
