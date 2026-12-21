class_name PersonChip
extends HBoxContainer
## A person (K2): their Avatar, their name, and marks for muted and
## speaking. The colour comes from their key (or name), so the same person
## looks the same in the people list and in chat.

var avatar: Avatar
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


func _init() -> void:
	B.spacing(self, &"xs")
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
	avatar = Avatar.of(display_name, key, size_dp)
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
