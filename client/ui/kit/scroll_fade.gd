class_name ScrollFade
extends Control
## A soft edge at the bottom of a ScrollContainer while more of its content
## is below (v0.2 R2): without it a cut-off row looks like the end of the
## list. It fades the content into `color` (the panel behind it), shows only
## while the scroll can still move down, and takes no input.
##
##     ScrollFade.attach(scroll)                    # over a Sheet's colour
##     ScrollFade.attach(scroll, &"surface")        # over another panel
##     ScrollFade.attach(scroll, &"sheet", true)    # with a "more" cue
##
## With `cue` (v0.4.0 R.22: pane sheets, where the words under the fold
## are often the point, "Locked in. Waiting for the others") a small round
## chevron sits at the fade's end: it says there is more, and a tap scrolls
## most of a page down.
##
## It is an internal child of the ScrollContainer (like its scroll bars):
## not part of the scrolled content, and placed again after each sort.

## Fade height in dp.
const HEIGHT_DP := 28.0
## Steps of the drawn gradient (a few bands look smooth at this height).
const STEPS := 8
## The cue's drawn size in dp (it takes taps over Ui.MIN_TOUCH).
const CUE_DP := 32.0
## A tap on the cue scrolls this share of the visible height.
const CUE_PAGE := 0.8

var scroll: ScrollContainer
## The colour token of the panel behind the scroll.
var color_token := &"sheet"
## The "more" cue, or null.
var cue: IconButton
var _scrolling: Tween


static func attach(s: ScrollContainer, token := &"sheet", with_cue := false) -> ScrollFade:
	var f := ScrollFade.new()
	f.scroll = s
	f.color_token = token
	if with_cue:
		f.cue = B.named(IconButton.make(&"chevron-down", "More below", f.page_down), "More") as IconButton
		f.cue.style = &"ChipButton"
		f.cue.size_dp = CUE_DP
		f.cue.icon_size = 16.0
		f.add_child(f.cue)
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
	if cue:
		var c := cue.get_combined_minimum_size()
		cue.size = c
		# At the end of the fade, not on the middle of the line it fades.
		cue.position = Vector2(size.x - c.x, size.y - c.y).round()
	queue_redraw()


## Scrolls most of a page down (the cue's tap).
func page_down() -> void:
	var bar := scroll.get_v_scroll_bar()
	var to := minf(bar.value + bar.page * CUE_PAGE, bar.max_value - bar.page)
	if _scrolling:
		_scrolling.kill()
	if Motion.reduce_motion:
		scroll.scroll_vertical = int(to)
		return
	_scrolling = create_tween()
	_scrolling.tween_property(scroll, "scroll_vertical", int(to), Motion.STANDARD).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _draw() -> void:
	var c := Ui.color(color_token)
	var band := size.y / STEPS
	for i in STEPS:
		var a := float(i + 1) / STEPS
		draw_rect(Rect2(0.0, band * i, size.x, band + 0.5), Color(c, a * a))
