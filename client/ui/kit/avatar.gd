class_name Avatar
extends Thumbnail
## A person, or a choice that stands for one, as a disc (0.4.0 M26.24):
## their portrait when there is one (a built-in avatar's, an NPC's), else
## their initial at INITIAL of the disc in white over their stable colour
## (color_for). The people list, chat, the person card, settings' keys and
## TileGrid's tiles all draw people this way, so one person looks the same
## everywhere, at 24 dp in a row or 80 dp on a card (K8).
##
##     row.set_leading(Avatar.of(u.name, u.key))
##     Avatar.of(name, key, 56.0, AvatarCatalog.portrait(&"ada"))

## The letter's height as a share of the disc.
const INITIAL := 0.45
## Colours that keep a white initial readable (contrast 3:1 or more).
const COLORS: Array[Color] = [
	Color("3f6fd8"), Color("b8673a"), Color("3f8f6b"), Color("8a5cc7"),
	Color("c2456b"), Color("2f8597"), Color("8b7a2e"), Color("5c6a8c"),
]

## The disc's diameter in dp (it keeps it at any UI size).
var size_dp := 32.0:
	set(v):
		size_dp = v
		_fit()
## Whose it is: the letter shown without a portrait ("?" for a blank name).
var letter := "?"


## `display_name` and `key` are data (a person's name and identity key);
## the colour follows the key when known, so a renamed person keeps it.
static func of(display_name: String, key := "", size_dp_ := 32.0, portrait: Texture2D = null) -> Avatar:
	var a := Avatar.new()
	a.size_dp = size_dp_
	a.set_person(display_name, key)
	a.texture = portrait
	return a


## The stable colour of a person: by key when known, else by name.
static func color_for(key: String) -> Color:
	return COLORS[absi(key.hash()) % COLORS.size()]


func _init() -> void:
	super()
	name = "Avatar"
	radius_dp = UiTokens.RADIUS_FULL
	fallback_icon = &""
	# Round in any row: a taller row (a subtitle) stretched it into a pill.
	size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_fit()


func _ready() -> void:
	super()
	Ui.scale_changed.connect(func(_s: float) -> void: _fit())


## Shows `display_name`'s initial in their colour (`key` first).
func set_person(display_name: String, key := "") -> void:
	var t := display_name.strip_edges()
	letter = t.left(1).to_upper() if t != "" else "?"
	tint = color_for(key if key != "" else t)
	accessibility_name = t


func _fit() -> void:
	custom_minimum_size = Vector2.ONE * Ui.dp(size_dp)
	queue_redraw()


func _draw() -> void:
	if texture or loading:
		super()
		return
	draw_rect(Rect2(Vector2.ZERO, size), tint)
	var font := get_theme_font(&"font", &"TitleLabel")
	var px := maxi(1, int(minf(size.x, size.y) * INITIAL))
	var w := font.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, px)
	var at := Vector2((size.x - w.x) * 0.5, (size.y - font.get_height(px)) * 0.5 + font.get_ascent(px))
	draw_string(font, at.round(), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color.WHITE)
