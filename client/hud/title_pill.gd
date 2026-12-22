class_name TitlePill
extends Card
## Phones: the open space's name over its host, with a lock, in place of the
## address field; a tap opens the address sheet (`pressed`). With no second
## line (a local file, an address alone) the name is centred on one line; a
## failed space shows its address and a warning. As wide as its text, up to
## MAX_DP and what its row has left beside the other buttons, so it never
## crowds Back or ⋯.

## Widest it grows (dp).
const MAX_DP := 300.0
## Drawn this tall on phones; still takes taps over Ui.MIN_TOUCH.
const HEIGHT_DP := 40.0
## Narrowest the text gets (dp).
const MIN_TEXT_DP := 48.0
const LOCK_PX := 14

var title_label: Label
var host_label: Label
var lock: TextureRect
var lines: VBoxContainer

var _icon := &"lock"
var _tone := &"neutral"


func _init() -> void:
	super()  # Card: focus mode and focus ring
	name = "TitlePill"
	B.look(self, &"PillCard")
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	accessibility_name = "Address"
	lock = TextureRect.new()
	lock.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	title_label = B.data(Text.line("", &"heading"))
	host_label = B.data(Text.line("", &"caption"))
	lines = B.named(B.vbox(&"none", [title_label, host_label]), "Lines")
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	var row := B.hbox(&"xs", [lock, lines])
	for c: Control in [lock, title_label, host_label, lines, row]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)


func _ready() -> void:
	Bind.on(self, Ui.colors_changed, _paint)
	_paint()


## Shows `title` over `subtitle` ("" hides the second line) after an icon
## (SpaceModel.site_icon) in its tone. Both lines are data.
func show_space(title: String, subtitle: String, icon: StringName, tone: StringName) -> void:
	_icon = icon
	_tone = tone
	title_label.text = title
	title_label.visible = title != ""
	host_label.text = subtitle
	host_label.visible = subtitle != ""
	_paint()
	fit()


## Sizes the text to fit beside the other visible controls in the row.
func fit() -> void:
	B.height(self, HEIGHT_DP)  # follows UI size
	# Trimmed labels measure zero wide, so give the lines their text's width.
	var want := maxf(_text_width(title_label) if title_label.visible else 0.0,
		_text_width(host_label) if host_label.visible else 0.0)
	var cap := Ui.dp(MAX_DP)
	var row := get_parent() as BoxContainer
	if row and row.size.x > 0.0:
		var others := 0.0
		for c: Control in row.get_children():
			if c.visible and c != self:
				others += c.get_combined_minimum_size().x + row.get_theme_constant(&"separation")
		var chrome := get_combined_minimum_size().x - lines.custom_minimum_size.x
		cap = minf(cap, row.size.x - others - chrome)
	lines.custom_minimum_size.x = maxf(minf(want + 1.0, cap), Ui.dp(MIN_TEXT_DP))


## fit() for a new UI size: first gives its width back, so that the row can
## shrink to the screen before its room is measured.
func refit() -> void:
	B.width(lines, MIN_TEXT_DP)
	Bind.next_frame(self, fit)


func _paint() -> void:
	B.icon(lock, _icon, LOCK_PX)
	lock.modulate = Ui.tone(_tone, &"fill")


static func _text_width(l: Label) -> float:
	var font := l.get_theme_font(&"font")
	return font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
