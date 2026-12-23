class_name NameTag
extends Node3D
## The tag over a person or an NPC: their name, a second line under it (a role:
## "Moderator", "NPC · Talk") and a dark rounded card behind both, drawn over
## the world so walls and stall lamps never cut it. RemoteAvatar sizes it
## (WorldText) and sets how much shows; TagStack lifts tags that would overlap
## on screen, nearest first, so a crowd's names stay apart. set_icon() puts an
## icon before the second line (an NPC's robot, a team's mark).

## Text sizes (Label3D pixels) and metres per pixel.
const NAME_PX := 48
const LINE_PX := 30
const PIXEL := 0.004
## Space between the name's line and the second line, metres (the lines
## are as tall as the font's ascent plus descent, as Label3D lays them out).
const LINE_GAP := -0.01
## Card padding around the text, metres.
const PAD := Vector2(0.08, 0.03)
const CARD := Color(0.06, 0.07, 0.09, 0.7)
## An icon's texture size, its height against the line's font size, and the gap
## after it against its own height.
const ICON_PX := 48
const ICON_EM := 0.85
const ICON_GAP := 0.25
## How fast a lifted tag moves to its new height (1/s).
const LIFT_RATE := 12.0

static var _font: Font
static var _shader: Shader
static var _icons := {}  # icon and colour -> Texture2D, shared by every tag

var name_label: Label3D
var line_label: Label3D
var card: MeshInstance3D
## The icon before the second line (null without one). The line and its icon
## centre together under the name.
var icon: Sprite3D
## Its resting height over the avatar's feet (metres).
var base_y := 2.05
## Metres TagStack lifts it by, and where it is on the way there.
var lift := 0.0
var lift_now := 0.0
## How much shows, 0 to 1 (RemoteAvatar: near fade times distance fade).
var alpha := 1.0
var _material: ShaderMaterial


func _init() -> void:
	name = "Tags"
	if _font == null:
		_font = load(ThemeBuilder.FONT_PATH)
		_shader = load("res://runtime/tags/tag_card.gdshader")
	card = MeshInstance3D.new()
	card.name = "Card"
	card.mesh = QuadMesh.new()
	card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_material = ShaderMaterial.new()
	_material.shader = _shader
	_material.set_shader_parameter(&"color", CARD)
	card.material_override = _material
	add_child(card)
	name_label = _label(0.0, NAME_PX)
	line_label = _label(0.0, LINE_PX)
	line_label.visible = false


func _enter_tree() -> void:
	TagStack.add(self)


func _exit_tree() -> void:
	TagStack.remove(self)


## Puts the tag at `y` metres over the feet.
func rest_at(y: float) -> void:
	base_y = y
	position.y = base_y + lift_now


## Sets the name and the second line ("" hides it), and fits the card.
func set_lines(name_text: String, line_text: String) -> void:
	name_label.text = name_text
	line_label.text = line_text
	line_label.visible = line_text != ""
	refit()


## Puts icon `icon_name` in `colour` before the second line; &"" takes it away.
func set_icon(icon_name: StringName, colour := Color.WHITE) -> void:
	if icon_name == &"":
		if icon:
			icon.queue_free()
			line_label.remove_child(icon)
			icon = null
			refit()
		return
	if icon == null:
		icon = Sprite3D.new()
		icon.name = "Icon"
		icon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		icon.no_depth_test = line_label.no_depth_test
		icon.render_priority = line_label.render_priority
		icon.pixel_size = _icon_m() / ICON_PX
		icon.modulate.a = alpha
		line_label.add_child(icon)  # shown and hidden with the line
	icon.texture = _icon_texture(icon_name, colour)
	refit()


## An icon's side, metres.
func _icon_m() -> float:
	return line_label.font_size * PIXEL * ICON_EM


static func _icon_texture(icon_name: StringName, colour: Color) -> Texture2D:
	var key := "%s#%s" % [icon_name, colour.to_html()]
	if not _icons.has(key):
		var img := UiIcons.image(icon_name, ICON_PX, colour)
		_icons[key] = ImageTexture.create_from_image(img) if img else PlaceholderTexture2D.new()
	return _icons[key]


## Fits the card to the lines that show: the text boxes as Label3D lays
## them out (a line is the font's height, centred on its label), so the
## words sit in the middle of the card, not on its edges. The bottom line
## sits at the tag's height and a name over a second line goes up, so the
## card never comes down over the head.
func refit() -> void:
	var two := line_label.visible and line_label.text != ""
	name_label.position.y = line_drop() if two else 0.0
	line_label.position.y = 0.0
	var lead := _icon_m() * (1.0 + ICON_GAP) if icon else 0.0
	line_label.position.x = lead * 0.5
	if icon:  # beside the text, facing the camera
		icon.offset.x = -(_width(line_label) * 0.5 + _icon_m() * (0.5 + ICON_GAP)) / icon.pixel_size
	var w := _width(name_label)
	var top := name_label.position.y + line_m(NAME_PX) * 0.5
	var bottom := -line_m(NAME_PX) * 0.5
	if two:
		w = maxf(w, _width(line_label) + lead)
		bottom = -line_m(LINE_PX) * 0.5
	var size := Vector2(w, top - bottom) + PAD * 2.0
	_material.set_shader_parameter(&"size", size)
	card.position.y = (top + bottom) * 0.5
	card.visible = name_label.text != "" or line_label.visible


## How tall a line of `px` text is, metres (ascent plus descent).
static func line_m(px: int) -> float:
	if _font == null:
		_font = load(ThemeBuilder.FONT_PATH)
	return _font.get_height(px) * PIXEL


## How far the second line's centre is under the name's, metres.
static func line_drop() -> float:
	return (line_m(NAME_PX) + line_m(LINE_PX)) * 0.5 + LINE_GAP


## The card's top edge over the avatar's feet, metres, with the tag's
## scale and lift (a speech bubble goes above it).
func top_y() -> float:
	if not card.visible:
		return position.y
	var s: Vector2 = _material.get_shader_parameter(&"size")
	return position.y + scale.y * (card.position.y + s.y * 0.5)


## The card's size (metres, unscaled) and its centre's height in the tag.
func card_rect() -> Rect2:
	var s: Vector2 = _material.get_shader_parameter(&"size")
	return Rect2(Vector2(-s.x * 0.5, card.position.y - s.y * 0.5), s)


## How much shows (0 hides it).
func set_alpha(a: float) -> void:
	if is_equal_approx(a, alpha) and visible == (a > 0.0):
		return
	alpha = a
	visible = a > 0.0
	_material.set_shader_parameter(&"fade", a)
	for l: Label3D in [name_label, line_label]:
		l.modulate.a = a
	if icon:
		icon.modulate.a = a


func _process(delta: float) -> void:
	TagStack.run(get_viewport())
	if not is_equal_approx(lift_now, lift):
		lift_now = lerpf(lift_now, lift, 1.0 - exp(-LIFT_RATE * delta))
		if absf(lift_now - lift) < 0.002:
			lift_now = lift
		position.y = base_y + lift_now


func _label(height: float, size: int) -> Label3D:
	var l := Label3D.new()
	l.font = _font
	l.position.y = height
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.fixed_size = false
	l.pixel_size = PIXEL
	l.font_size = size
	l.outline_size = 0  # the card keeps it readable
	l.modulate = Ui.color(&"world_text")
	l.no_depth_test = true  # over the world, like the card
	l.render_priority = 1  # over the card
	l.width = 600
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # names; lines come translated
	add_child(l)
	return l


func _width(l: Label3D) -> float:
	return minf(_font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.font_size).x, l.width) * PIXEL
