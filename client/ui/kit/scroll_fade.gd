class_name ScrollFade
extends Control
## A soft edge at the bottom of a ScrollContainer while more of its content
## is below (v0.2 R2): without it a cut-off row looks like the end of the
## list. It fades the content into `color` (the panel behind it), shows only
## while the scroll can still move down, and takes no input.
##
##     ScrollFade.attach(scroll)                    # over a Sheet's colour
##     ScrollFade.attach(scroll, &"surface")        # over another panel
##
## It is an internal child of the ScrollContainer (like its scroll bars):
## not part of the scrolled content, and placed again after each sort.

## Fade height in dp.
const HEIGHT_DP := 28.0
## Steps of the drawn gradient (a few bands look smooth at this height).
const STEPS := 8

var scroll: ScrollContainer
## The colour token of the panel behind the scroll.
var color_token := &"sheet"


static func attach(s: ScrollContainer, token := &"sheet") -> ScrollFade:
	var f := ScrollFade.new()
	f.scroll = s
	f.color_token = token
	s.add_child(f, false, Node.INTERNAL_MODE_BACK)  # drawn last: over the content
	return f


func _init() -> void:
	name = "ScrollFade"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func _ready() -> void:
	scroll.resized.connect(_update)
	# The container lays out every child it sorts, this one too: place it
	# again once it has.
	scroll.sort_children.connect(_update, CONNECT_DEFERRED)
	scroll.get_v_scroll_bar().value_changed.connect(func(_v: float) -> void: _update())
	scroll.get_v_scroll_bar().changed.connect(_update)
	Ui.colors_changed.connect(queue_redraw)
	Ui.scale_changed.connect(func(_s: float) -> void: _update())
	_update()


## True while some of the content is below the visible part.
func more_below() -> bool:
	var bar := scroll.get_v_scroll_bar()
	return bar.max_value - bar.page - bar.value > 1.0


func _update() -> void:
	var h := Ui.dp(HEIGHT_DP)
	var bar := scroll.get_v_scroll_bar()
	position = Vector2(0.0, scroll.size.y - h)
	size = Vector2(scroll.size.x - (bar.size.x if bar.visible else 0.0), h)  # the bar stays clear
	visible = more_below()
	queue_redraw()


func _draw() -> void:
	var c := Ui.color(color_token)
	var band := size.y / STEPS
	for i in STEPS:
		var a := float(i + 1) / STEPS
		draw_rect(Rect2(0.0, band * i, size.x, band + 0.5), Color(c, a * a))
