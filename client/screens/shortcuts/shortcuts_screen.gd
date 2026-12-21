class_name ShortcutsScreen
extends Screen
## Keyboard shortcuts (v0.2 M7.13, review D6): Ctrl+/ or the menu. A kit
## Dialog with a SheetHeader and a KeyList per group, moving keys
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
	var moving := KeyList.make(tr("Moving"))
	for pair: Array in m.moving():
		moving.add_action(pair[0], pair[1])
	for pair: Array in m.pointer():
		moving.add_text(pair[0], pair[1])
	var browsing := KeyList.make(tr("Browsing"))
	for pair: Array in m.commands():
		browsing.add_shortcut(pair[0], pair[1])
	var split := B.split(moving, browsing)
	split.gap = &"2xl"
	rows = B.named(B.vbox(&"lg", [split]), "Rows")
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


func _closed_by_dialog() -> void:
	if _from_dialog:
		return
	_from_dialog = true
	close()
