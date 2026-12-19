class_name PersonChip
extends HBoxContainer
## A person (K2): their initial in a stable colour, their name, and marks
## for muted and speaking. The colour comes from their key (or name), so
## the same person looks the same in the people list and in chat.

## Colours that keep a white initial readable (contrast 3:1 or more).
const COLORS: Array[Color] = [
	Color("3f6fd8"), Color("b8673a"), Color("3f8f6b"), Color("8a5cc7"),
	Color("c2456b"), Color("2f8597"), Color("8b7a2e"), Color("5c6a8c"),
]

var avatar: Control
var name_label: Label
var muted_icon: TextureRect
var _ring: Control
var person := ""
var muted := false:
	set(v):
		muted = v
		muted_icon.visible = v
var speaking := false:
	set(v):
		speaking = v
		_ring.visible = v


static func make(display_name: String, key := "", size_dp := 32.0) -> PersonChip:
	var c := PersonChip.new()
	c.set_person(display_name, key, size_dp)
	return c


## The stable colour of a person: by key when known, else by name.
static func color_for(key: String) -> Color:
	return COLORS[absi(key.hash()) % COLORS.size()]


## Just the round initial (for ListRow leading slots, chat).
static func initial(display_name: String, key := "", size_dp := 32.0) -> Control:
	var dot := PanelContainer.new()
	dot.name = "Avatar"
	var style := StyleBoxFlat.new()
	style.bg_color = color_for(key if key != "" else display_name)
	style.set_corner_radius_all(roundi(Ui.dp(size_dp * 0.5)))
	dot.add_theme_stylebox_override(&"panel", style)
	dot.custom_minimum_size = Vector2.ONE * Ui.dp(size_dp)
	# Round in any row: a taller row (a subtitle) stretched it into a pill.
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := Label.new()
	l.text = display_name.strip_edges().left(1).to_upper() if display_name.strip_edges() != "" else "?"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_color_override(&"font_color", Color.WHITE)
	dot.add_child(l)
	return dot


func _init() -> void:
	theme_type_variation = &"SnugHBox"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_label = Text.line("")
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	muted_icon = TextureRect.new()
	muted_icon.name = "Muted"
	muted_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	muted_icon.visible = false
	muted_icon.tooltip_text = "Muted"
	_ring = Control.new()
	_ring.visible = false


func _ready() -> void:
	Ui.colors_changed.connect(_on_colors_changed)
	_on_colors_changed()


func set_person(display_name: String, key := "", size_dp := 32.0) -> void:
	person = key if key != "" else display_name
	for c in get_children():
		remove_child(c)
		if c != name_label and c != muted_icon:
			c.queue_free()
	avatar = PersonChip.initial(display_name, key, size_dp)
	add_child(avatar)
	# Speaking: an accent ring around the initial (voice comes later).
	_ring = _SpeakingRing.new()
	_ring.visible = speaking
	_ring.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	avatar.add_child(_ring)
	name_label.text = display_name
	add_child(name_label)
	add_child(muted_icon)


func _on_colors_changed() -> void:
	muted_icon.texture = Ui.icon(&"message-square-off", 18)
	muted_icon.modulate = Ui.color(&"muted")


class _SpeakingRing:
	extends Control

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := minf(size.x, size.y) * 0.5
		draw_arc(size * 0.5, r + Ui.dp(2), 0.0, TAU, 40, Ui.color(&"accent"), Ui.dp(2), true)
