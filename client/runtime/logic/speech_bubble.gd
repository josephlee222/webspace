class_name SpeechBubble
extends Node3D
## What an NPC says, over its head (v0.3 M17.10): at most two lines of
## dark text on a light rounded card that faces the camera, for SECONDS,
## then it fades. A longer line is cut at a word with "…" (the chat keeps
## it whole). Text and card are measured with the app's font, so the card
## fits the words on every OS.

const SECONDS := 4.0
const FADE_S := 0.4
const MAX_LINES := 2
## Text size and line width, in Label3D units (pixel_size metres each).
const FONT_SIZE := 40
const WIDTH_PX := 520
const PIXEL := 0.004
## Card padding around the text, metres.
const PAD := Vector2(0.07, 0.045)
const TEXT_COLOR := Color(0.12, 0.13, 0.16)
const CARD_COLOR := Color(1.0, 1.0, 0.96, 0.92)

static var _font: Font
static var _shader: Shader

var label: Label3D
var card: MeshInstance3D
var _material: ShaderMaterial
var _left := 0.0


func _init() -> void:
	name = "Bubble"
	visible = false
	if _font == null:
		_font = load(ThemeBuilder.FONT_PATH)
		_shader = load("res://runtime/logic/speech_bubble.gdshader")
	card = MeshInstance3D.new()
	card.name = "Card"
	card.mesh = QuadMesh.new()
	card.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_material = ShaderMaterial.new()
	_material.shader = _shader
	_material.set_shader_parameter(&"color", CARD_COLOR)
	_material.render_priority = 0
	card.material_override = _material
	add_child(card)
	label = Label3D.new()
	label.name = "Text"
	label.font = _font
	label.font_size = FONT_SIZE
	label.pixel_size = PIXEL
	label.width = WIDTH_PX
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = TEXT_COLOR
	label.outline_size = 0
	label.render_priority = 1  # over the card (both are transparent)
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # the space's words
	add_child(label)


## Shows `text` for SECONDS (a new line replaces the one showing).
func say(text: String) -> void:
	var shown := fit(text.strip_edges())
	if shown == "":
		hide_now()
		return
	label.text = shown
	var size := _measure(shown) * PIXEL + PAD * 2.0
	_material.set_shader_parameter(&"size", size)
	# Grows upwards from its node: a second line never covers the name.
	card.position.y = size.y * 0.5
	label.position.y = size.y * 0.5
	_material.set_shader_parameter(&"fade", 1.0)
	label.modulate.a = 1.0
	_left = SECONDS
	visible = true


func hide_now() -> void:
	_left = 0.0
	visible = false


## Seconds it still shows.
func time_left() -> float:
	return _left


## `text` cut at a word so it takes at most MAX_LINES lines, with "…".
static func fit(text: String) -> String:
	if text == "" or _lines(text) <= MAX_LINES:
		return text
	var words := text.split(" ", false)
	var n := words.size()
	while n > 1:
		n -= 1
		var cut := " ".join(words.slice(0, n)) + "…"
		if _lines(cut) <= MAX_LINES:
			return cut
	return text.left(24) + "…"


func _process(delta: float) -> void:
	if _left <= 0.0:
		return
	_left -= delta
	var a := clampf(_left / FADE_S, 0.0, 1.0)
	_material.set_shader_parameter(&"fade", a)
	label.modulate.a = a
	if _left <= 0.0:
		visible = false


static func _lines(text: String) -> int:
	if _font == null:
		_font = load(ThemeBuilder.FONT_PATH)
	var h := _font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, WIDTH_PX, FONT_SIZE).y
	return maxi(1, roundi(h / _font.get_height(FONT_SIZE)))


## The text's size in Label3D pixels.
static func _measure(text: String) -> Vector2:
	return _font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, WIDTH_PX, FONT_SIZE)
