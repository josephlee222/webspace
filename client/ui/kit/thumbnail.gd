class_name Thumbnail
extends Control
## A picture of a place with rounded corners: start page cards, the space
## loading card, the portal card. A tinted placeholder sits behind it, a
## Skeleton pulses while it loads, and a fallback icon shows when there is no
## picture. One shader rounds the corners in a single pass (no clip buffer), so
## a grid of them stays cheap on phones.
##
##     var t := Thumbnail.make(Places.tint(address))
##     t.loading = true
##     Places.load_thumbnail(path, func(tex: Texture2D) -> void: t.texture = tex)

enum Fit { COVER, CONTAIN }

const MASK := preload("res://ui/kit/rounded_mask.gdshader")
## Covers: how much darker the ground and lighter the letter than the tint,
## and the letter's height as a share of the box (at most this many dp).
const COVER_SHADE := 0.5
const COVER_LIGHT := 0.25
const COVER_LETTER := 0.42
const COVER_LETTER_MAX_DP := 56.0

## Corner radius in dp.
@export var radius_dp := float(UiTokens.RADIUS_LG):
	set(v):
		radius_dp = v
		_update_mask()
## Round only the top corners (a picture on top of a card).
@export var top_only := false:
	set(v):
		top_only = v
		_update_mask()
## Fills the box and crops (COVER), or fits inside it (CONTAIN).
@export var fit := Fit.COVER:
	set(v):
		fit = v
		queue_redraw()
## Width over height: the least height follows the width a layout gives it,
## so the picture keeps this shape. 0: any shape.
var ratio := 0.0:
	set(v):
		ratio = v
		_keep_ratio()
## The colour behind the picture; transparent uses the theme's "raised".
var tint := Color(0, 0, 0, 0):
	set(v):
		tint = v
		queue_redraw()
## The picture; null shows the fallback icon (unless loading).
var texture: Texture2D:
	set(v):
		texture = v
		if v != null:
			loading = false
		queue_redraw()
## A pulsing placeholder until the picture arrives.
var loading := false:
	set(v):
		loading = v
		_update_skeleton()
		queue_redraw()
## Icon (res://ui/icons) drawn when there is no picture; empty for none.
var fallback_icon := &"box":
	set(v):
		fallback_icon = v
		queue_redraw()
## The fallback icon's size in dp; 0 picks 24 or 40 from the box size.
var fallback_icon_dp := 0.0:
	set(v):
		fallback_icon_dp = v
		queue_redraw()
## The fallback icon's colour; transparent uses the theme's "muted" (an
## icon disc, like the error page's, passes its tone).
var fallback_icon_color := Color(0, 0, 0, 0):
	set(v):
		fallback_icon_color = v
		queue_redraw()

## A cover instead of the fallback icon (v0.3 P3): the first letter of a
## place's title over a deep shade of its tint, in the tint itself. Empty
## for the icon.
var initial := "":
	set(v):
		initial = v.strip_edges().left(1).to_upper()
		queue_redraw()

var _skeleton: Skeleton


static func make(tint_: Color = Color(0, 0, 0, 0), radius := float(UiTokens.RADIUS_LG)) -> Thumbnail:
	var t := Thumbnail.new()
	t.tint = tint_
	t.radius_dp = radius
	return t


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	material = ShaderMaterial.new()
	(material as ShaderMaterial).shader = MASK
	resized.connect(_update_mask)
	resized.connect(_keep_ratio)


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _update_mask())
	Ui.colors_changed.connect(queue_redraw)
	_update_mask()


func _update_skeleton() -> void:
	if loading and _skeleton == null:
		_skeleton = Skeleton.new()
		_skeleton.name = "Skeleton"
		_skeleton.radius_dp = 0.0  # the mask rounds it
		_skeleton.use_parent_material = true
		_skeleton.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(_skeleton)
	elif not loading and _skeleton:
		_skeleton.queue_free()
		_skeleton = null


## Corner radii in local pixels: top-left, top-right, bottom-right, bottom-left.
func radii() -> Vector4:
	var r := minf(Ui.dp(radius_dp), minf(size.x, size.y) * 0.5)
	return Vector4(r, r, 0.0, 0.0) if top_only else Vector4(r, r, r, r)


func _keep_ratio() -> void:
	if ratio > 0.0:
		custom_minimum_size.y = roundf(size.x / ratio)


func _update_mask() -> void:
	var m := material as ShaderMaterial
	m.set_shader_parameter(&"radii", radii())
	m.set_shader_parameter(&"box_size", size)
	queue_redraw()


## Where the picture is drawn and which part of it (local pixels, texels).
func picture_rects() -> Array[Rect2]:
	var ts := texture.get_size() if texture else Vector2.ONE
	var box := Rect2(Vector2.ZERO, size)
	if fit == Fit.CONTAIN:
		var s := minf(size.x / ts.x, size.y / ts.y)
		var drawn := ts * s
		return [Rect2((size - drawn) * 0.5, drawn), Rect2(Vector2.ZERO, ts)]
	var k := maxf(size.x / ts.x, size.y / ts.y)
	var src := size / k
	return [box, Rect2((ts - src) * 0.5, src)]


func _draw() -> void:
	var base := tint if tint.a > 0.0 else Ui.color(&"raised")
	var cover := texture == null and not loading and initial != ""
	draw_rect(Rect2(Vector2.ZERO, size), base.darkened(COVER_SHADE) if cover else base)
	if texture:
		var r := picture_rects()
		draw_texture_rect_region(texture, r[0], r[1])
	elif cover:
		var font := get_theme_font(&"font", &"TitleLabel")
		var px := int(minf(size.y * COVER_LETTER, Ui.dp(COVER_LETTER_MAX_DP)))
		var w := font.get_string_size(initial, HORIZONTAL_ALIGNMENT_LEFT, -1, px)
		var at := Vector2((size.x - w.x) * 0.5, (size.y - font.get_height(px)) * 0.5 + font.get_ascent(px))
		draw_string(font, at.round(), initial, HORIZONTAL_ALIGNMENT_LEFT, -1, px, base.lightened(COVER_LIGHT))
	elif not loading and fallback_icon != &"":
		# Two sizes only, so the icon cache stays small.
		var dp := fallback_icon_dp if fallback_icon_dp > 0.0 else (24.0 if minf(size.x, size.y) < Ui.dp(120) else 40.0)
		var icon := Ui.icon(fallback_icon, dp)
		if icon:
			var c := fallback_icon_color if fallback_icon_color.a > 0.0 else Color(Ui.color(&"muted"), 0.8)
			draw_texture(icon, ((size - icon.get_size()) * 0.5).round(), c)


## A picture that was loading has arrived (null: there is none, so the
## tint or fallback icon stays).
func loaded(tex: Texture2D) -> void:
	loading = false
	texture = tex
