class_name QrCode
extends Control
## A QR code for a phone's camera: dark on white in every theme, with the empty
## border cameras need, drawn in whole pixels per module so its edges stay
## sharp.
##
##     var qr := QrCode.new()
##     qr.modules = modules  # row by row, 1 = dark, a square

const SIDE_DP := 208.0
const MARGINS_DP := 96.0  # kept beside it on a window too narrow for SIDE_DP
const BORDER := 4  # modules, by the standard

var modules := PackedByteArray():
	set(v):
		modules = v
		queue_redraw()


func _init() -> void:
	name = "QrCode"
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: update_minimum_size())
	get_viewport().size_changed.connect(update_minimum_size)


func _get_minimum_size() -> Vector2:
	var side := Ui.dp(SIDE_DP)
	if is_inside_tree():
		side = minf(side, get_viewport_rect().size.x - Ui.dp(MARGINS_DP))
	return Vector2.ONE * floorf(side)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color.WHITE)
	var n := int(sqrt(modules.size()))
	if n == 0:
		return
	var px := maxf(floorf(minf(size.x, size.y) / (n + 2 * BORDER)), 1.0)
	var at := ((size - Vector2.ONE * px * n) * 0.5).floor()
	for y in n:
		var x := 0
		while x < n:
			var run := x
			while run < n and modules[y * n + run] == 1:
				run += 1
			if run > x:
				draw_rect(Rect2(at + Vector2(x, y) * px, Vector2(run - x, 1) * px), Color.BLACK)
			x = run + 1
