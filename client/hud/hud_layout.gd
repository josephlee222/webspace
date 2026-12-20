class_name HudLayout
extends Control
## Places every in-space HUD control (plan M6.11). Controls register with a
## slot instead of anchoring themselves, so the phone (compact) and the
## larger layouts are decided here, in one place, and new buttons never
## collide with old ones.
##
##   TOP      the browser bar: Back, title pill and ⋯ on phones; the full
##            toolbar on larger screens
##   TOP_END  right end of the top row (people count)
##   BANNER   under the top row, centred (reconnect banner)
##   LOG      chat lines: under the top row on phones (the bottom left is
##            the move stick's), bottom left on larger screens
##   THUMB    bottom right cluster: the first control (jump) sits in the
##            corner, the next ones around it; register_above_thumb()
##            controls (the Interact button) stack above the cluster
##   HINT     bottom left (the move stick hint)
##   STATS    under the top row at the left, clear of side sheets (a
##            game's HUD stats); on phones the chat lines go under it
##
## On phones the chrome fades to 25% after 4 s without a touch on it while
## you explore, and comes back on a tap on it or in the top 48 dp. It stays
## up while a sheet or the portal card is open (hold()) and outside spaces.
##
## On larger screens the top row sits on a solid toolbar band (the chrome
## colour, a hairline under it) like a desktop browser, so the bar reads as
## part of the window rather than floating over the space, and clicks on it
## never reach the space (mouse look).

signal compact_changed(compact: bool)

enum Slot { TOP, TOP_END, BANNER, LOG, THUMB, HINT, STATS }
const ABOVE_THUMB := &"hud_above_thumb"

const MARGIN := 12.0  # dp from the safe area's edge
## Phones: the top row sits this close to the top (P1), and the chat lines
## over the world are at most this wide, or LOG_SHARE_COMPACT of the screen.
const TOP_MARGIN_COMPACT := 8.0
const LOG_W_COMPACT := 320.0
const LOG_SHARE_COMPACT := 0.4
const LOG_W := 380.0  # dp: the chat log's width on larger screens
const LOG_MIN_W := 200.0  # dp: the narrowest chat log
const EDGE_LINE := 1.0  # dp: the line under the toolbar band
const GAP := 8.0  # dp between controls
const IDLE_HIDE_S := 4.0
const HIDDEN_ALPHA := 0.25
const TOP_BAND := 48.0  # dp: a tap this close to the top brings chrome back
const BANNER_MAX_W := 560.0  # dp: the reconnect banner's width on wide screens

var compact := false
## Where the thumb cluster is (local), from the last arrange.
var thumb_area := Rect2()
## Height kept free above the top row (the tab strip), in canvas units.
var top_inset := 0.0:
	set(value):
		top_inset = value
		queue_arrange()
## In a loaded space: the only time chrome may fade.
var in_space := false:
	set(value):
		in_space = value
		wake()

var _slots := {}  # Slot -> Control
var _thumb: Array[Control] = []
var _holds := {}  # key -> true
var _idle := 0.0
var _faded := false
var _fade: Tween
var _arrange_queued := false
var _band: ColorRect
var _thumb_at := Vector2(-1.0, -1.0)  # the cluster's corner now, and where it slides to
var _thumb_to := Vector2.ZERO


func _init() -> void:
	name = "HudLayout"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band = ColorRect.new()
	_band.name = "Toolbar"
	_band.visible = false
	_band.draw.connect(_draw_band_edge)
	add_child(_band)  # first: behind every slot
	for slot in Slot.values():
		var c: Control
		match slot:
			Slot.TOP, Slot.TOP_END, Slot.STATS:
				c = B.hbox()
			Slot.LOG:
				c = B.vbox()
			_:
				c = Control.new()
		c.name = Slot.keys()[slot]
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE  # boxes keep the theme's 8 dp (GAP)
		add_child(c)
		_slots[slot] = c
	(_slots[Slot.TOP_END] as HBoxContainer).alignment = BoxContainer.ALIGNMENT_END


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(func() -> void: _thumb_at.x = -1.0; queue_arrange())  # a new size: no slide
	Ui.scale_changed.connect(func(_s: float) -> void: queue_arrange())
	Ui.colors_changed.connect(_on_colors_changed)
	UiStack.covers_changed.connect(queue_arrange)  # a side panel came or went: the cluster slides
	_on_colors_changed()
	queue_arrange()


## No bar once the HUD is gone (a closed app, tests): panels use the top.
func _exit_tree() -> void:
	UiStack.top_clearance = 0.0
	UiStack.notice_top = -1.0
	UiStack.notice_blockers = []


## The container of `slot` (tests and callers that need its rect).
func slot(s: Slot) -> Control:
	return _slots[s]


## Moves `c` into `slot`. THUMB places controls by registration order.
func register(c: Control, s: Slot) -> void:
	var box: Control = _slots[s]
	if c.get_parent():
		c.get_parent().remove_child(c)
	box.add_child(c)
	if s == Slot.THUMB:
		_thumb.append(c)
	elif s == Slot.TOP:
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.visibility_changed.connect(queue_arrange)
	c.minimum_size_changed.connect(queue_arrange)
	queue_arrange()


## Puts `c` above the thumb cluster, right edges aligned with the corner
## (the Interact pill above Jump, v0.2 M10.12).
func register_above_thumb(c: Control) -> void:
	c.set_meta(ABOVE_THUMB, true)
	register(c, Slot.THUMB)


## Keeps chrome shown while `key` is held (a sheet, the portal card).
func hold(key: StringName, on: bool) -> void:
	if on:
		_holds[key] = true
		wake()
	else:
		_holds.erase(key)


## Shows the chrome and restarts the idle timer.
func wake() -> void:
	_idle = 0.0
	if _faded:
		_faded = false
		_set_alpha(1.0, Motion.FAST)


func is_faded() -> bool:
	return _faded


func queue_arrange() -> void:
	if not _arrange_queued:
		_arrange_queued = true
		_arrange.call_deferred()


func _process(delta: float) -> void:
	HudLane.publish(self)
	if _thumb_at != _thumb_to:
		_thumb_at = ThumbCluster.slide(_thumb_at, _thumb_to, delta)
		queue_arrange()
	if not compact or not in_space or not _holds.is_empty() or _faded:
		_idle = 0.0
		return
	if UiStack.any_open():
		_idle = 0.0
		return
	_idle += delta
	if _idle >= IDLE_HIDE_S:
		_faded = true
		_set_alpha(HIDDEN_ALPHA, Motion.SLOW)


func _input(event: InputEvent) -> void:
	var t := event as InputEventScreenTouch
	var m := event as InputEventMouseButton
	var pos := Vector2.ZERO
	if t and t.pressed:
		pos = t.position
	elif m and m.pressed and m.device != InputEvent.DEVICE_ID_EMULATION:
		pos = m.position
	else:
		return
	var local := get_global_transform_with_canvas().affine_inverse() * pos
	if local.y <= top_inset + Ui.dp(TOP_BAND) or _on_chrome(local):
		wake()


func _on_chrome(local: Vector2) -> bool:
	for s in [Slot.TOP, Slot.TOP_END, Slot.LOG, Slot.THUMB, Slot.BANNER]:
		for c: Control in _slots[s].get_children():
			if not c.visible:
				continue
			var r := Ui.touch_rect(c)
			r.position -= global_position
			if r.has_point(local):
				return true
	return false


func _set_alpha(a: float, duration: float) -> void:
	if _fade:
		_fade.kill()
	_fade = create_tween().set_parallel()
	for s in [Slot.TOP, Slot.TOP_END, Slot.LOG, Slot.THUMB, Slot.HINT]:
		_fade.tween_property(_slots[s], "modulate:a", a, Motion.REDUCED if Motion.reduce_motion else duration)


## The toolbar band's rect (local; empty when it does not show).
func toolbar_rect() -> Rect2:
	return _band.get_rect() if _band.visible else Rect2()


func _shows_any(box: Control) -> bool:
	for c: Control in box.get_children():
		if c.visible:
			return true
	return false


func _on_colors_changed() -> void:
	_band.color = Ui.color(&"chrome")
	_band.queue_redraw()


func _draw_band_edge() -> void:
	var t := Ui.dp(EDGE_LINE)
	_band.draw_rect(Rect2(0.0, _band.size.y - t, _band.size.x, t), Ui.color(&"border"))


## Room the thumb cluster takes from the right edge (0 when none shows):
## bottom cards on phones keep clear of it.
func thumb_clearance() -> float:
	return size.x - thumb_area.position.x + Ui.dp(GAP) if thumb_area.size.x > 0.0 else 0.0


func _arrange() -> void:
	_arrange_queued = false
	if not is_inside_tree():
		return
	var was := compact
	compact = Ui.is_compact(get_viewport())
	var m := Ui.dp(MARGIN)
	var gap := Ui.dp(GAP)
	var w := size.x
	var h := size.y

	var end: Control = _slots[Slot.TOP_END]
	var end_size := end.get_combined_minimum_size()
	var top: Control = _slots[Slot.TOP]
	var top_h := maxf(top.get_combined_minimum_size().y, end_size.y)
	# Larger screens: a toolbar band with GAP above and below the row.
	var band := not compact and _shows_any(top)
	var y0 := top_inset + (gap if band else (Ui.dp(TOP_MARGIN_COMPACT) if compact else m))
	_band.visible = band
	if band:
		_band.position = Vector2(0.0, top_inset)
		_band.size = Vector2(w, top_h + 2.0 * gap)
	end.position = Vector2(w - m - end_size.x, y0 + (top_h - end_size.y) * 0.5)
	end.size = end_size
	var end_w := end_size.x + gap if end_size.x > 0.0 else 0.0
	top.position = Vector2(m, y0)
	top.size = Vector2(maxf(w - 2.0 * m - end_w, 0.0), top_h)

	var below := y0 + top_h + gap
	# Side panels open under the bar (the band's bottom edge, or the
	# phone's floating row), never over it.
	var bar_bottom := (top_inset + top_h + 2.0 * gap) if band else (y0 + top_h)
	UiStack.top_clearance = bar_bottom if _shows_any(top) and is_visible_in_tree() else top_inset
	# The banner gets a set width (the screen, up to BANNER_MAX_W) and is as
	# tall as its text needs at that width. Sizing it by its minimum width
	# instead let a wrapping message shrink it to one word per line.
	var banner: Control = _slots[Slot.BANNER]
	var bw := minf(maxf(w - 2.0 * m, 0.0), Ui.dp(BANNER_MAX_W))
	for c: Control in banner.get_children():
		if c.visible and c.size.x != bw:
			c.size = Vector2(bw, c.size.y)
	var b := _content_size(banner)
	if b != Vector2.ZERO:
		b.x = maxf(b.x, bw)
	banner.size = b
	banner.position = Vector2((w - b.x) * 0.5, below)
	for c: Control in banner.get_children():
		c.position = Vector2.ZERO
		c.size = b

	# The cluster slides to the free area's corner (R.27; at once at first).
	_thumb_to = ThumbCluster.corner_in(UiStack.free_area(size), size, m)
	if _thumb_at.x < 0.0 or Motion.reduce_motion or not is_visible_in_tree():
		_thumb_at = _thumb_to
	var thumb_rect := _arrange_thumb(_thumb_at, gap)
	thumb_area = thumb_rect
	# Snackbars sit above the thumb cluster while it shows.
	UiStack.bottom_clearance = h - thumb_rect.position.y + gap - m if thumb_rect.size.y > 0.0 and is_visible_in_tree() else 0.0

	var log: Control = _slots[Slot.LOG]
	var log_cap := minf(Ui.dp(LOG_W_COMPACT), w * LOG_SHARE_COMPACT) if compact else Ui.dp(LOG_W)
	var log_w := minf(maxf(log_cap, Ui.dp(LOG_MIN_W)), maxf(thumb_rect.position.x - 2.0 * m, Ui.dp(LOG_MIN_W)))
	var log_size := Vector2(log_w, log.get_combined_minimum_size().y)
	var hint: Control = _slots[Slot.HINT]
	var hs := _content_size(hint)
	hint.size = hs
	hint.position = Vector2(m, h - m - hs.y)
	for c: Control in hint.get_children():
		c.position = Vector2.ZERO
		c.size = hs
	var banner_h := b.y + gap if b.y > 0.0 else 0.0
	var stats: Control = _slots[Slot.STATS]
	var ss := stats.get_combined_minimum_size() if _shows_any(stats) else Vector2.ZERO
	stats.size = ss
	stats.position = Vector2(m, below + banner_h + (gap if band else 0.0))  # clear of the toolbar band
	if compact:
		log.position = Vector2(m, below + banner_h + (ss.y + gap if ss.y > 0.0 else 0.0))
	else:
		log.position = Vector2(m, h - m - log_size.y - (hs.y + gap if hs.y > 0.0 else 0.0))
	log.size = log_size
	if was != compact:
		compact_changed.emit(compact)


## The thumb cluster (ThumbCluster). Returns its bounding rect.
func _arrange_thumb(corner: Vector2, gap: float) -> Rect2:
	var box: Control = _slots[Slot.THUMB]
	box.position = Vector2.ZERO
	box.size = size
	var shown := _thumb.filter(func(c: Control) -> bool: return c.visible and c.get_parent() == box)
	return ThumbCluster.arrange(shown, corner, gap, Ui.dp(MARGIN))


func _content_size(box: Control) -> Vector2:
	var out := Vector2.ZERO
	for c: Control in box.get_children():
		if c.visible:
			out = out.max(c.get_combined_minimum_size())
	return out
