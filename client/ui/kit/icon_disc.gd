class_name IconDisc
extends Thumbnail
## A large icon in a tinted circle (v0.2 M7-A): the error page's problem
## icon, a quiz answer's right or wrong. The tone is a palette colour
## (&"good", &"danger", &"warn", &"accent", &"muted"), so it follows dark,
## light and high contrast; the disc is the page colour mixed with it.
##
##     IconDisc.of(&"check", &"good", 88.0)

## Share of the tone in the disc colour.
const TINT := 0.16

## Palette colour of the icon and the disc's tint.
var tone := &"muted":
	set(v):
		tone = v
		_recolor()
## Diameter in dp.
var size_dp := 72.0:
	set(v):
		size_dp = v
		_resize()
## The icon's size in dp.
var icon_dp := 32.0:
	set(v):
		icon_dp = v
		fallback_icon_dp = v


static func of(icon: StringName, tone_ := &"muted", diameter := 72.0, icon_size := 32.0) -> IconDisc:
	var d := IconDisc.new()
	d.fallback_icon = icon
	d.tone = tone_
	d.size_dp = diameter
	d.icon_dp = icon_size
	return d


func _init() -> void:
	super()
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	fallback_icon_dp = icon_dp


func _ready() -> void:
	super()
	Ui.colors_changed.connect(_recolor)
	Ui.scale_changed.connect(func(_s: float) -> void: _resize())
	_resize()
	_recolor()


func _resize() -> void:
	radius_dp = size_dp * 0.5
	custom_minimum_size = Vector2.ONE * Ui.dp(size_dp)


func _recolor() -> void:
	var t := Ui.color(tone)
	var disc := Ui.color(&"bg").lerp(t, TINT)
	disc.a = 1.0
	tint = disc
	fallback_icon_color = t
