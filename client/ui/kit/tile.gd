class_name Tile
extends Button
## One choice in a TileGrid (v0.2 M7-A): a round picture (or a coloured
## initial while there is none), a name and an optional small tag such as
## "Default" or "Imported". The chosen tile gets an accent ring. Keys and
## gamepads move between tiles and press them like any button.
##
##     var t := Tile.make(&"robot", "Robot", "Default")
##     t.picture.texture = preview

## Picture diameter in dp.
const PICTURE_DP := 64.0
## Smallest tile width in dp (TileGrid fits as many columns as this allows).
const MIN_WIDTH_DP := 112.0
## Width of the chosen tile's ring in dp.
const RING_DP := 2.0

## What TileGrid.chosen reports.
var id := &""
var picture: Thumbnail
var initial_label: Label
var name_label: Label
var tag: StatusChip
var box: VBoxContainer
## Shows the accent ring (TileGrid sets it).
var selected := false:
	set(v):
		selected = v
		queue_redraw()


## `title` is data (an avatar's or space's name); `tag_text` ("" for none)
## is translated.
static func make(id_: StringName, title: String, tag_text := "", texture: Texture2D = null) -> Tile:
	var t := Tile.new()
	t.id = id_
	t.title = title
	t.tag.text = tag_text
	t.tag.visible = tag_text != ""
	t.set_picture(texture)
	return t


func _init() -> void:
	theme_type_variation = &"TileButton"
	focus_mode = Control.FOCUS_ALL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picture = B.named(Thumbnail.make(Color(0, 0, 0, 0), PICTURE_DP * 0.5), "Picture")
	picture.fallback_icon = &""
	picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	initial_label = B.named(B.data(Text.title("")), "Initial")
	initial_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	initial_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	initial_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	picture.add_child(initial_label)
	name_label = B.named(B.data(Text.line("")), "Name")
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag = B.named(StatusChip.make(""), "Tag")
	tag.small = true
	tag.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	tag.visible = false
	box = B.vbox(&"Snug", [picture, name_label, tag])
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c: Control in [picture, name_label, tag]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	box.minimum_size_changed.connect(_fit)
	resized.connect(_fit)


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _fit())
	Ui.colors_changed.connect(_recolor)
	_recolor()
	_fit()


var title: String:
	get:
		return name_label.text
	set(v):
		name_label.text = v
		accessibility_name = v
		var t := v.strip_edges()
		initial_label.text = t.left(1).to_upper() if t != "" else "?"
		_recolor()


## False for pictures that stand on their own (stamps): no coloured
## ground behind them.
var tinted := true:
	set(v):
		tinted = v
		_recolor()


## Sets (or clears) the picture; without one the tile shows the initial.
func set_picture(tex: Texture2D) -> void:
	picture.texture = tex
	initial_label.visible = tex == null


func _recolor() -> void:
	if picture == null:
		return
	initial_label.visible = picture.texture == null
	picture.tint = PersonChip.color_for(String(id) if id != &"" else title) if tinted else Color(0, 0, 0, 0)
	initial_label.add_theme_color_override(&"font_color", Color.WHITE)


## The box sits inside the style's content margins; the button is as big
## as the box needs (a Button ignores its children's sizes).
func _fit() -> void:
	picture.custom_minimum_size = Vector2.ONE * Ui.dp(PICTURE_DP)
	var sb := get_theme_stylebox(&"normal")
	var tl := Vector2(sb.get_margin(SIDE_LEFT), sb.get_margin(SIDE_TOP)) if sb else Vector2.ZERO
	var br := Vector2(sb.get_margin(SIDE_RIGHT), sb.get_margin(SIDE_BOTTOM)) if sb else Vector2.ZERO
	var need := box.get_combined_minimum_size()
	var want := Vector2(maxf(Ui.dp(MIN_WIDTH_DP), need.x + tl.x + br.x), need.y + tl.y + br.y)
	if custom_minimum_size != want:
		custom_minimum_size = want
	box.position = tl
	box.size = Vector2(maxf(size.x - tl.x - br.x, need.x), need.y)


func _draw() -> void:
	if not selected:
		return
	var ring := StyleBoxFlat.new()
	ring.draw_center = false
	ring.border_color = Ui.color(&"accent")
	ring.set_border_width_all(roundi(Ui.dp(RING_DP)))
	ring.set_corner_radius_all(roundi(Ui.dp(UiTokens.RADIUS_MD)))
	draw_style_box(ring, Rect2(Vector2.ZERO, size))
