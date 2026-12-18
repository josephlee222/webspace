class_name IconButton
extends Button
## A button showing one icon (and optional text), at least 44 dp square
## (plan M6.18). Flat by default, as in the toolbars; set `style` for the
## filled looks. The tooltip names the shortcut, e.g. "Back (Alt+Left)".

## Theme variations: "FlatButton" (default), "" (filled), "AccentButton",
## "ChipButton".
@export var style := &"FlatButton":
	set(value):
		style = value
		theme_type_variation = value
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
## MIN_TOUCH (touch_pad), so a compact toolbar stays as easy to hit (P1).
@export var size_dp := 48.0:  # Ui.MIN_TOUCH
	set(value):
		size_dp = value
		_refresh()


## A tile: the icon above its label, STACKED_DP tall (the phone address
## sheet's commands, v0.3 P1).
@export var stacked := false:
	set(value):
		stacked = value
		_refresh()

const STACKED_DP := 64.0


static func make(name: StringName, tip: String, action := Callable(), label := "") -> IconButton:
	var b := IconButton.new()
	b.icon_name = name
	b.tooltip_text = tip
	b.text = label
	if label == "":
		# "Back (Alt+Left)": the name is "Back", the shortcut its description.
		var cut := tip.find(" (")
		b.accessibility_name = tip.left(cut) if cut > 0 else tip
		if cut > 0:
			b.accessibility_description = tip.substr(cut + 2).trim_suffix(")")
	if action.is_valid():
		b.pressed.connect(action)
	return b


func _init() -> void:
	theme_type_variation = style
	focus_mode = Control.FOCUS_ALL
	icon_alignment = HORIZONTAL_ALIGNMENT_CENTER


func _ready() -> void:
	button_down.connect(func() -> void:
		Motion.press(self)
		Haptics.tap())
	TouchTooltip.attach(self)
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh())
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
	elif text != "":
		icon_alignment = HORIZONTAL_ALIGNMENT_LEFT


## Taps this far past each edge still count (see size_dp).
func touch_pad() -> Vector2:
	return Ui.touch_pad(size)


func _has_point(point: Vector2) -> bool:
	var p := touch_pad()
	return Rect2(-p, size + 2.0 * p).has_point(point)
