class_name NameTag
extends Node3D
## The tag over a person or an NPC (v0.4.0 R.26, mockup board 6): their
## name, a second line under it (a role: "Moderator", "NPC · Talk") and a
## dark rounded card behind both, drawn over the world so walls and stall
## lamps never cut it. RemoteAvatar sizes it (WorldText) and sets how much
## shows; TagStack lifts tags that would overlap on screen, nearest first,
## so a crowd's names stay apart. `lead` keeps room left of the second
## line for an icon (the NPC chip).

## Text sizes (Label3D pixels) and metres per pixel.
const NAME_PX := 48
const LINE_PX := 30
const PIXEL := 0.004
## The second line's centre under the name's, metres.
const LINE_GAP := 0.14
## Card padding around the text, metres.
const PAD := Vector2(0.08, 0.035)
const CARD := Color(0.06, 0.07, 0.09, 0.7)
## How fast a lifted tag moves to its new height (1/s).
const LIFT_RATE := 12.0

static var _font: Font
static var _shader: Shader

var name_label: Label3D
var line_label: Label3D
var card: MeshInstance3D
## Room left of the second line (metres): its icon.
var lead := 0.0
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
	line_label = _label(-LINE_GAP, LINE_PX)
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


## Fits the card to the lines that show.
func refit() -> void:
	var w := _width(name_label)
	var top := NAME_PX * PIXEL * 0.5
	var bottom := -top
	if line_label.visible and line_label.text != "":
		w = maxf(w, _width(line_label) + lead * 2.0)
		bottom = -LINE_GAP - LINE_PX * PIXEL * 0.5
	var size := Vector2(w, top - bottom) + PAD * 2.0
	_material.set_shader_parameter(&"size", size)
	card.position.y = (top + bottom) * 0.5
	card.visible = name_label.text != "" or line_label.visible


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
		for icon in l.get_children():  # an icon beside a line (the NPC chip)
			if icon is SpriteBase3D:
				(icon as SpriteBase3D).modulate.a = a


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
