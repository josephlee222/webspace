class_name ScrimChip
extends WorldPanel
## A pill over the 3D world: a dark scrim, an optional icon or keycap, and one
## line of white text. It reads on bright skies and dark floors alike, in every
## theme, because the scrim is the same in all of them; outlined text over the
## world is for running chat only.
##
##     ScrimChip.make("Sit on the bench").set_key(&"interact")
##     ScrimChip.make("1 420 pts · 2nd", &"trophy")
##     chip.value = "34"      # the number it is about, bold, in `tone`
##     chip.marked = true     # an outline: the one that is yours

var label: Label
var value_label: Label
## The value's tone (UiTokens.TONES): a clock running out is &"warn".
var tone := &"neutral":
	set(v):
		tone = v
		value_label.theme_type_variation = UiTokens.text_type(UiTokens.WORLD_VALUE, v)
## An outline round it: the one that is yours.
var marked := false:
	set(v):
		marked = v
		theme_type_variation = &"ScrimChipMarked" if v else &"ScrimChip"
var icon_rect: TextureRect
## The icon's own colour (a team's); PLAIN is the words' colour.
var icon_colour := PLAIN:
	set(v):
		icon_colour = v
		_refresh_icon()
var key_cap: KeyCap
var _icon := &""

const ICON_DP := 16.0
## icon_colour: no colour of its own.
const PLAIN := Color(0, 0, 0, 0)


static func make(text_: String, icon := &"") -> ScrimChip:
	var c := ScrimChip.new()
	c.text = text_
	c.icon_name = icon
	return c


func _init() -> void:
	super()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var row := B.hbox(&"")
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	icon_rect = TextureRect.new()
	icon_rect.name = "Icon"
	icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	icon_rect.visible = false
	row.add_child(icon_rect)
	key_cap = KeyCap.new()
	key_cap.name = "Key"
	key_cap.over_world = true
	key_cap.visible = false
	row.add_child(key_cap)
	label = Label.new()
	label.name = "Text"
	label.theme_type_variation = &"WorldChipLabel"
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	value_label = Label.new()
	value_label.name = "Value"
	value_label.theme_type_variation = UiTokens.text_type(UiTokens.WORLD_VALUE)
	value_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	value_label.visible = false
	row.add_child(value_label)


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh_icon())
	_refresh_icon()


var text: String:
	get:
		return label.text
	set(v):
		label.text = v
		label.visible = v != "" or value == ""
		accessibility_name = v


## A number or a time after the text, larger; "" for none. Data: never
## translated.
var value: String:
	get:
		return value_label.text
	set(v):
		value_label.text = v
		value_label.visible = v != ""
		label.visible = label.text != "" or v == ""


var icon_name: StringName:
	get:
		return _icon
	set(v):
		_icon = v
		_refresh_icon()


## Shows the live key of `action` before the text (an interact prompt).
func set_key(action: StringName) -> ScrimChip:
	key_cap.action = action
	key_cap.refresh()
	key_cap.visible = true
	return self


## Shows fixed keys before the text.
func set_keys(names: Array) -> ScrimChip:
	key_cap.action = &""
	key_cap.keys = PackedStringArray(names)
	key_cap.visible = not names.is_empty()
	return self


## Text that is data (a score, a person's name): never translated.
func as_data() -> ScrimChip:
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return self


func _refresh_icon() -> void:
	icon_rect.texture = Ui.icon(_icon, ICON_DP, Ui.color(&"world_text") if icon_colour == PLAIN else icon_colour) if _icon != &"" else null
	icon_rect.visible = _icon != &""
