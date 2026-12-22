class_name IconButton
extends Button
## A button showing one icon (and optional text), at least 44 dp square. Plain
## by default, as in the toolbars; set_look() for the other looks (B.button's).
## The tooltip names the shortcut, e.g. "Back (Alt+Left)".
##
## A tool that is on: `selected` fills it with the accent and tells screen
## readers it is pressed. The owner decides what is selected; a press never
## flips it by itself. Something on that is not a tool (the bookmark star) sets
## `selected_look` to &"tonal" for a softer accent.

## Look and tone (UiTokens.BUTTON_LOOKS / BUTTON_SHAPES, BUTTON_TONES).
var look := &"plain"
var tone := &"neutral"
## On: the accent fill and a pressed state (toggle mode). ToolGroup sets it
## for its tools; anything else may too.
var selected := false:
	set(value):
		selected = value
		toggle_mode = true
		set_pressed_no_signal(value)
		_restyle()
## The look while selected (always the accent tone): &"filled" for the
## tool in use, &"tonal" for something on that is not a tool.
var selected_look := &"filled":
	set(value):
		selected_look = value
		_restyle()
## Icon name in res://ui/icons.
@export var icon_name := &"":
	set(value):
		icon_name = value
		_refresh()
## Icon size in dp.
@export var icon_size := 20.0:
	set(value):
		icon_size = value
		_refresh()
## Drawn size in dp. Under Ui.MIN_TOUCH the button still takes taps over
## MIN_TOUCH (touch_pad), so a compact toolbar stays as easy to hit.
@export var size_dp := 48.0:  # Ui.MIN_TOUCH
	set(value):
		size_dp = value
		_refresh()

## The words beside or under the icon, "" for an icon alone. Where there is
## no room for them, `label_shown` hides them and they stay its name for
## screen readers.
var label := "":
	set(value):
		label = value
		_show_label()
var label_shown := true:
	set(value):
		label_shown = value
		_show_label()

## The icon over its text (the editor's tool rail, the emote wheel's
## emotes, RadialMenu).
@export var stacked := false:
	set(value):
		stacked = value
		_refresh()

const STACKED_DP := 64.0


static func make(name: StringName, tip: String, action := Callable(), label_ := "") -> IconButton:
	var b := IconButton.new()
	b.icon_name = name
	b.tooltip_text = tip
	if label_ != "":
		b.label = label_
	else:
		# "Back (Alt+Left)": the name is "Back", the shortcut its description.
		var cut := tip.find(" (")
		b.accessibility_name = tip.left(cut) if cut > 0 else tip
		if cut > 0:
			b.accessibility_description = tip.substr(cut + 2).trim_suffix(")")
	if action.is_valid():
		b.pressed.connect(action)
	return b


## Sets the look and tone (B.button's) shown while not selected.
func set_look(look_: StringName, tone_ := &"neutral") -> void:
	look = look_
	tone = tone_
	_restyle()


func _restyle() -> void:
	theme_type_variation = UiTokens.button_type(selected_look, &"accent") if selected else UiTokens.button_type(look, tone)


func _init() -> void:
	_restyle()
	focus_mode = Control.FOCUS_ALL
	icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# The owner decides: a press asks, `selected` shows the answer.
	toggled.connect(func(_on: bool) -> void: set_pressed_no_signal(selected))


func _ready() -> void:
	button_down.connect(func() -> void:
		Motion.press(self)
		Haptics.tap())
	TouchTooltip.attach(self)
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh())
	_refresh()


func _show_label() -> void:
	text = label if label_shown else ""
	accessibility_name = "" if label_shown else label
	_refresh()


func _refresh() -> void:
	if not is_inside_tree():
		return
	icon = Ui.icon(icon_name, icon_size) if icon_name != &"" else null
	var side := Ui.dp(size_dp)
	custom_minimum_size = Vector2(side, maxf(side, Ui.dp(STACKED_DP)) if stacked else side)
	if stacked:
		icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
	else:
		icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if text == "" else HORIZONTAL_ALIGNMENT_LEFT
		vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER


## Taps this far past each edge still count (see size_dp).
func touch_pad() -> Vector2:
	return Ui.touch_pad(size)


func _has_point(point: Vector2) -> bool:
	var p := touch_pad()
	return Rect2(-p, size + 2.0 * p).has_point(point)
