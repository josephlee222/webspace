class_name TitlePill
extends Card
## Phones (plan M6.11): the open space's name over its host, with a lock,
## in place of the address field; a tap opens the address sheet (`pressed`).
## As wide as its text, up to MAX_DP and what its row has left beside the
## other buttons, so it never crowds Back or ⋯.

## Widest it grows (dp).
const MAX_DP := 300.0
## Drawn this tall on phones; still takes taps over Ui.MIN_TOUCH (P1).
const HEIGHT_DP := 40.0
## Narrowest the text gets (dp).
const MIN_TEXT_DP := 48.0
const LOCK_PX := 14

var title_label: Label
var host_label: Label
var lock: TextureRect
var lines: VBoxContainer

var _title := ""
var _url := ""
var _secure := true


func _init() -> void:
	name = "TitlePill"
	theme_type_variation = &"PillCard"
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	accessibility_name = "Address"
	lock = TextureRect.new()
	lock.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	title_label = Text.line("", &"HeadingLabel")
	host_label = Text.line("", &"CaptionLabel")
	lines = B.named(B.vbox(&"Flush", [title_label, host_label]), "Lines")
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	var row := B.hbox(&"Snug", [lock, lines])
	for c: Control in [lock, title_label, host_label, lines, row]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)


func _ready() -> void:
	Bind.on(self, Ui.colors_changed, _paint)
	_paint()


## Shows `title` ("" while unknown: the address alone) and `url`.
func show_space(title: String, url: String, secure: bool) -> void:
	_title = title
	_url = url
	_secure = secure
	var host := url.get_slice("://", 1).get_slice("/", 0) if "://" in url else url.get_slice("/", 0)
	title_label.text = title
	title_label.visible = title != ""
	host_label.text = host if title != "" else url
	_paint()
	fit()


## Sizes the text to fit beside the other visible controls in the row.
func fit() -> void:
	custom_minimum_size.y = Ui.dp(HEIGHT_DP)  # follows UI size
	# Trimmed labels measure zero wide, so give the lines their text's width.
	var want := maxf(_text_width(title_label) if title_label.visible else 0.0, _text_width(host_label))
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


func _paint() -> void:
	lock.texture = Ui.icon(&"lock", LOCK_PX) if _secure else Ui.icon(&"lock-open", LOCK_PX)
	lock.modulate = Ui.color(&"muted" if _secure else &"warn")


static func _text_width(l: Label) -> float:
	var font := l.get_theme_font(&"font")
	return font.get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size(&"font_size")).x
