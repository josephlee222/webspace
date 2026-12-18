class_name IconImage
extends TextureRect
## One icon of the app's set on its own (v0.3 M13.24): a pane's `icon`
## block, a picture beside a line. The tone is a palette colour (&"text",
## &"muted", &"accent", &"good", &"warn", &"danger"), so it follows dark,
## light and high contrast and a space's accent. An unknown name shows
## nothing (a space can't ship icons).
##
##     var star := IconImage.of(&"star", 32.0, &"accent")

var icon_name := &"":
	set(v):
		icon_name = v
		_refresh()
## Size in dp (before the UI size).
var size_dp := 24.0:
	set(v):
		size_dp = v
		_refresh()
var tone := &"text":
	set(v):
		tone = v
		_recolor()


static func of(icon: StringName, dp := 24.0, tone_ := &"text") -> IconImage:
	var i := IconImage.new()
	i.icon_name = icon
	i.size_dp = dp
	i.tone = tone_
	return i


func _init() -> void:
	name = "Icon"
	stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	expand_mode = TextureRect.EXPAND_KEEP_SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _ready() -> void:
	Ui.scale_changed.connect(_on_scale)
	Ui.colors_changed.connect(_recolor)
	_refresh()
	_recolor()


## True when the app has an icon called `n`.
static func known(n: StringName) -> bool:
	return n != &"" and UiIcons.has(n)


func _on_scale(_s: float) -> void:
	_refresh()


func _refresh() -> void:
	var ok := known(icon_name)
	texture = Ui.icon(icon_name, size_dp) if ok else null
	visible = ok


func _recolor() -> void:
	modulate = Ui.color(tone)
