class_name ShortcutsScreen
extends Screen
## Keyboard shortcuts (v0.2 M7.13, review D6): Ctrl+/ or the menu. A kit
## Dialog with a SheetHeader and a row of keycaps per command, moving keys
## first (they follow Settings > Controls), then the app's shortcuts, all
## generated from the tables, so nothing is listed by hand. It replaces
## the cheat sheet the old menu carried. Back, Esc or a click outside
## close it.

## The dialog grows up to this share of the window's height, less its
## header and padding (dp); past that the rows scroll under a fade (D3).
const HEIGHT_SHARE := 0.85
const CHROME_DP := 112.0
## The dialog's width on larger screens, and on expanded ones, where Moving
## and Browsing sit side by side, dp.
const WIDTH_DP := 480.0
const WIDE_DP := 880.0

## The mouse rows' text takes this many times the label's width.
const POINTER_RATIO := 2.5

## The open dialog (tests).
var dialog: Dialog
var rows: VBoxContainer
var _scroll: ScrollContainer
var _from_dialog := false


func make_model() -> ScreenModel:
	return ShortcutsModel.new()


func build() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func present() -> void:
	show()
	_from_dialog = false
	var m := model as ShortcutsModel
	var moving: Array = []
	for pair: Array in m.moving():
		moving.append(_row(pair[0], KeyCap.for_action(pair[1])))
	for pair: Array in m.pointer():
		var how := B.expand(B.data(Text.wrapped(pair[1], &"MutedLabel"))) as Label
		how.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		how.size_flags_stretch_ratio = POINTER_RATIO
		moving.append(_row(pair[0], how))
	var browsing: Array = []
	for pair: Array in m.commands():
		browsing.append(_row(pair[0], KeyCap.parse(pair[1])))
	# Two columns once the dialog is wide enough (Split), one under the other below.
	var split := B.split(B.section("Moving", moving), B.section("Browsing", browsing))
	split.gap = &"xxl"
	rows = B.named(B.vbox(&"Loose", [split]), "Rows")
	_scroll = B.scroll(rows)
	ScrollFade.attach(_scroll)  # more rows below the edge
	rows.minimum_size_changed.connect(_fit_list)
	_fit_list()
	dialog = Dialog.make("")
	dialog.name = "Shortcuts"
	dialog.desktop_width = WIDE_DP if Ui.size_class(get_viewport()) == UiTokens.SizeClass.EXPANDED else WIDTH_DP
	dialog.title_label.visible = false
	var head := SheetHeader.make("Keyboard shortcuts")
	head.closed.connect(close)
	dialog.add_content(head)
	dialog.add_content(_scroll)
	dialog.chosen.connect(func(_id: StringName, _t: String) -> void: _closed_by_dialog())
	dialog.open(self)


func conceal() -> void:
	if dialog and dialog.is_open() and not _from_dialog:
		_from_dialog = true
		dialog.close()


## The list is as tall as its rows, up to HEIGHT_SHARE of the window; past
## that it scrolls.
func _fit_list() -> void:
	var room := get_viewport_rect().size.y * HEIGHT_SHARE - Ui.dp(CHROME_DP)
	_scroll.custom_minimum_size.y = maxf(0.0, minf(room, rows.get_combined_minimum_size().y))


func _row(label: String, keys: Control) -> Control:
	return B.hbox(&"", [B.expand(Text.body(label)), keys])


func _closed_by_dialog() -> void:
	if _from_dialog:
		return
	_from_dialog = true
	close()
