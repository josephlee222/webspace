class_name Badge
extends Control
## A count or a dot on the corner of a button or tab: unread chat, people
## waiting. 0 hides it; past 99 it shows "99+".
##
##     var b := Badge.attach(chat_button)
##     b.count = 3

const MAX_SHOWN := 99

## The number shown; 0 hides the badge.
var count := 0:
	set(v):
		count = maxi(v, 0)
		_refresh()
## A plain dot instead of a number (something new, no count).
var dot := false:
	set(v):
		dot = v
		_refresh()
## What the count is, for screen readers: "3 new", or "3 here".
var noun := "new":
	set(v):
		noun = v
		_refresh()
## Wholly inside its corner instead of over it: for options in a row that
## scrolls, which cuts off whatever sticks out (TabRow, SegmentedControl).
var inside := false:
	set(v):
		inside = v
		_refresh()
## Tone of the fill (UiTokens.TONES): danger (alerts), accent (unread) or
## neutral (a plain count).
var tone := &"danger":
	set(v):
		tone = v
		queue_redraw()


## Puts a badge on the top-right corner of `target`.
static func attach(target: Control) -> Badge:
	var b := Badge.new()
	b.name = "Badge"
	target.add_child(b)
	b.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	return b


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _ready() -> void:
	Ui.colors_changed.connect(queue_redraw)
	Ui.scale_changed.connect(func(_s: float) -> void: _refresh())
	_refresh()


func text() -> String:
	if dot or count == 0:
		return ""
	return str(count) if count <= MAX_SHOWN else "%d+" % MAX_SHOWN


func _refresh() -> void:
	visible = dot or count > 0
	accessibility_name = "%s %s" % [text(), noun] if count > 0 else ("New" if dot else "")
	var h := Ui.dp(10 if dot else 18)
	var w := h
	if not dot and count > 0:
		var font := get_theme_font(&"font", &"Label")
		w = maxf(h, font.get_string_size(text(), HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size()).x + Ui.dp(10))
	custom_minimum_size = Vector2(w, h)  # first: the size can't go under it
	size = custom_minimum_size
	# Centred on the parent's top-right corner, nudged inside.
	position = Vector2(-w - Ui.dp(2), Ui.dp(2)) if inside else Vector2(-w * 0.5 - Ui.dp(4), -h * 0.5 + Ui.dp(4))
	if get_parent() is Control:
		position.x += (get_parent() as Control).size.x
	queue_redraw()


func _font_size() -> int:
	return roundi(Ui.dp(11))


func _notification(what: int) -> void:
	if what == NOTIFICATION_PARENTED and get_parent() is Control:
		(get_parent() as Control).resized.connect(_refresh)


func _draw() -> void:
	var box := StyleBoxFlat.new()
	var bg := Ui.tone(tone, &"fill")
	box.bg_color = bg
	box.set_corner_radius_all(roundi(size.y * 0.5))
	draw_style_box(box, Rect2(Vector2.ZERO, size))
	var t := text()
	if t == "":
		return
	var font := get_theme_font(&"font", &"Label")
	var fs := _font_size()
	var ink := Ui.tone(tone, &"on_fill")
	var tw := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var baseline := (size.y + font.get_ascent(fs) - font.get_descent(fs)) * 0.5
	draw_string(font, Vector2((size.x - tw) * 0.5, baseline), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ink)
