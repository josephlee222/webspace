class_name Tile
extends Button
## One choice in a TileGrid, in one of four forms:
##   ROUND  a round picture (an Avatar: its coloured initial while there is
##          none), a name and an optional small tag ("Default",
##          "Imported"): avatars, stamps.
##   CARD   a picture across the top, a name and a line
##          under it: New space's templates.
##   PICTURE  only a picture, wider than high; the name is
##          its tooltip: what a frame on a wall shows.
##   FACE   only a small round picture; the name is its tooltip: avatars where
##          a row has to stay short (a browser's first visit).
## The chosen tile reads the same in all: an accent ring, a tick in the
## corner, its name in the accent, and the button's pressed state (screen
## readers say "selected"). Keys and gamepads move between tiles and press
## them like any button.
##
##     var t := Tile.make(&"robot", "Robot", "Default")
##     var c := Tile.card(&"garden", "Garden", "A pond, a stage and a tree", picture)

enum Form { ROUND, CARD, FACE, PICTURE }

## Picture diameter in dp (ROUND, FACE), and height (PICTURE: FACE_DP too).
const PICTURE_DP := 64.0
const FACE_DP := 44.0
## A CARD's picture is as wide as the tile, in this shape.
const CARD_RATIO := 16.0 / 9.0
## Smallest tile width in dp (TileGrid fits as many columns as this allows).
const MIN_WIDTH_DP := 112.0
const CARD_MIN_WIDTH_DP := 150.0
const FACE_MIN_WIDTH_DP := 56.0
const PICTURE_MIN_WIDTH_DP := 76.0
## Width of the chosen tile's ring, and its tick's size, in dp.
const RING_DP := 2.0
const TICK_DP := 20.0

## What TileGrid.chosen reports.
var id := &""
var form := Form.ROUND
## An Avatar in the ROUND form, a Thumbnail across the top in CARD.
var picture: Thumbnail
var name_label: Label
## ROUND: the small tag under the name.
var tag: StatusChip
## CARD: the line under the name.
var line_label: Label
var box: VBoxContainer
var _mark: Control  # over the box: the ring and tick draw on top of the picture
## Chosen (TileGrid sets it): ring, tick, accent name, pressed state.
var selected := false:
	set(v):
		selected = v
		set_pressed_no_signal(v)
		_recolor()


## A ROUND tile. `title` is data (an avatar's or stamp's name); `tag_text`
## ("" for none) is translated.
static func make(id_: StringName, title: String, tag_text := "", texture: Texture2D = null) -> Tile:
	var t := Tile.new(Form.ROUND)
	t.id = id_
	t.title = title
	t.tag.text = tag_text
	t.tag.visible = tag_text != ""
	t.set_picture(texture)
	return t


## A CARD tile: `title` and `line` are translated (a template's name and
## what it starts with).
static func card(id_: StringName, title: String, line := "", texture: Texture2D = null) -> Tile:
	var t := Tile.new(Form.CARD)
	t.id = id_
	t.title = title
	t.name_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_INHERIT
	t.line_label.text = line
	t.line_label.visible = line != ""
	t.set_picture(texture)
	return t


## A PICTURE tile; `title` is translated already.
static func picture_only(id_: StringName, title: String, texture: Texture2D = null) -> Tile:
	var t := Tile.new(Form.PICTURE)
	t.id = id_
	t.title = title
	t.set_picture(texture)
	return t


## A FACE tile; `title` is data, as in make().
static func face(id_: StringName, title: String, texture: Texture2D = null) -> Tile:
	var t := Tile.new(Form.FACE)
	t.id = id_
	t.title = title
	t.set_picture(texture)
	return t


func _init(form_ := Form.ROUND) -> void:
	form = form_
	theme_type_variation = &"TileButton"
	toggle_mode = true  # the chosen one is pressed: its state reaches screen readers
	focus_mode = Control.FOCUS_ALL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label = B.named(B.data(Text.line("")), "Name")
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var parts: Array[Control] = []
	if form == Form.CARD:
		picture = B.named(Thumbnail.make(Color(0, 0, 0, 0), UiTokens.RADIUS_SM), "Picture") as Thumbnail
		picture.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line_label = B.named(Text.wrapped("", &"caption"), "Line") as Label
		line_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		parts = [picture, name_label, line_label]
	elif form == Form.PICTURE:
		picture = B.named(Thumbnail.make(Color(0, 0, 0, 0), UiTokens.RADIUS_SM), "Picture") as Thumbnail
		picture.fallback_icon = &"image"
		picture.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.visible = false
		parts = [picture, name_label]
	else:
		picture = B.named(Avatar.of("", "", FACE_DP if form == Form.FACE else PICTURE_DP), "Picture") as Thumbnail
		tag = B.named(StatusChip.make(""), "Tag")
		tag.small = true
		tag.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		tag.visible = false
		name_label.visible = form == Form.ROUND
		parts = [picture, name_label, tag]
	box = B.vbox(&"xxs" if form == Form.CARD else &"xs", parts)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for c: Control in parts:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	_mark = Control.new()
	_mark.name = "Mark"
	_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mark.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_mark.draw.connect(_draw_mark)
	add_child(_mark)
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
		if form in [Form.FACE, Form.PICTURE]:
			tooltip_text = v
		_recolor()


## False for pictures that stand on their own (stamps): no coloured
## ground behind them.
var tinted := true:
	set(v):
		tinted = v
		_recolor()


## Sets (or clears) the picture; without one a ROUND tile shows the initial.
func set_picture(tex: Texture2D) -> void:
	picture.texture = tex


func _recolor() -> void:
	if picture == null:
		return
	if picture is Avatar:
		(picture as Avatar).set_person(title, String(id))
		if not tinted:
			picture.tint = Color(0, 0, 0, 0)
	Text.style(name_label, &"body", &"accent" if selected else &"neutral")
	if _mark:
		_mark.queue_redraw()


## The box sits inside the style's content margins; the button is as big
## as the box needs (a Button ignores its children's sizes).
func _fit() -> void:
	var sb := get_theme_stylebox(&"normal")
	var tl := Vector2(sb.get_margin(SIDE_LEFT), sb.get_margin(SIDE_TOP)) if sb else Vector2.ZERO
	var br := Vector2(sb.get_margin(SIDE_RIGHT), sb.get_margin(SIDE_BOTTOM)) if sb else Vector2.ZERO
	if form == Form.PICTURE:
		B.height(picture, FACE_DP)
	elif form == Form.CARD:  # follows the width, which the grid decides
		picture.custom_minimum_size.y = roundf(maxf(size.x - tl.x - br.x, Ui.dp(CARD_MIN_WIDTH_DP)) / CARD_RATIO)
	var need := box.get_combined_minimum_size()
	var least := Ui.dp({Form.CARD: CARD_MIN_WIDTH_DP, Form.FACE: FACE_MIN_WIDTH_DP,
		Form.PICTURE: PICTURE_MIN_WIDTH_DP}.get(form, MIN_WIDTH_DP))
	var want := Vector2(maxf(least, need.x + tl.x + br.x), need.y + tl.y + br.y)
	if custom_minimum_size != want:
		custom_minimum_size = want
	box.position = tl
	box.size = Vector2(maxf(size.x - tl.x - br.x, need.x), need.y)


func _draw_mark() -> void:
	if not selected:
		return
	var ring := StyleBoxFlat.new()
	ring.draw_center = false
	ring.border_color = Ui.color(&"accent")
	ring.set_border_width_all(roundi(Ui.dp(RING_DP)))
	ring.set_corner_radius_all(roundi(Ui.dp(UiTokens.RADIUS_MD)))
	_mark.draw_style_box(ring, Rect2(Vector2.ZERO, size))
	# The tick: an accent disc with a check, in the top right corner.
	var r := Ui.dp(TICK_DP) * 0.5
	var at := Vector2(size.x - r - Ui.dp(UiTokens.SPACE_XS), r + Ui.dp(UiTokens.SPACE_XS))
	_mark.draw_circle(at, r, Ui.tone(&"accent", &"fill"))
	var tick := Ui.icon(&"check", TICK_DP * 0.7, Ui.tone(&"accent", &"on_fill"))
	if tick:
		_mark.draw_texture(tick, (at - tick.get_size() * 0.5).round())
