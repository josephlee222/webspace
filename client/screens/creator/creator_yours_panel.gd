class_name CreatorYoursPanel
extends WorldPanel
## The "Make it yours" list over the world (CreatorYours): each line goes to
## what it is about, its circle ticks it by hand. The heading folds the list
## away to one line and back; the X puts it away for good.

const WIDTH_DP := 312.0
const FOLDED_DP := 272.0
const TICK_DP := 40.0

var fold: Button
var count_label: Label
var rows: VBoxContainer
var _yours: CreatorYours
## Folded to its heading; a phone folds it once a line is tapped, since the
## thing it selects lies under it.
var _folded := false
var _compact := false
var _opens := 0
var _room := -1.0  # what was free under the tool bar when it was last placed
var _head: HBoxContainer
var _scroll: ScrollContainer


func _init(yours: CreatorYours) -> void:
	super()
	name = "Yours"
	tall = true
	_yours = yours
	fold = B.named(B.button(tr("Make it yours"), &"plain", func() -> void: _fold(not _folded)), "Fold") as Button
	fold.alignment = HORIZONTAL_ALIGNMENT_LEFT
	fold.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	count_label = B.data(Text.caption("")) as Label
	var away := B.named(IconButton.make(&"x", tr("Put this list away"), _put_away), "Away")
	rows = B.named(B.vbox(&"none"), "Rows") as VBoxContainer
	_head = B.hbox(&"xs", [B.expand(fold), B.align(count_label), away])
	_scroll = B.scroll(rows)
	add_child(B.vbox(&"none", [_head, _scroll]))


## Shows how far the list is; hidden while `covered`, or once put away.
func show_state(ready: bool, covered: bool, compact: bool) -> void:
	_compact = compact
	visible = ready and not covered and not _yours.away
	if not visible:
		return
	if _opens != _yours.opens:
		_opens = _yours.opens
		_folded = compact and _yours.done_count() > 0
		_room = -1.0
		_fill()
	for i in _yours.lines.size():
		var tick := rows.get_child(i).get_child(0) as IconButton
		var done: bool = _yours.lines[i].done
		tick.icon_name = &"circle-check" if done else &"circle"
		tick.set_look(&"plain", &"accent" if done else &"neutral")
		tick.tooltip_text = tr("Done: tap to untick") if done else tr("Tick when it is done")
	count_label.text = tr("%d of %d") % [_yours.done_count(), _yours.lines.size()]
	B.icon(fold, &"chevron-down" if _folded else &"chevron-up", 18)
	_scroll.visible = not _folded


## Sized for the world: `free` px are left under the tool bar, `most` in all,
## `widest` across. Whenever the room changes and the list would reach over the
## tools (a phone held sideways) it folds; opened there, it scrolls when even
## the whole world is too short. Without room for its heading it hides.
func fit(free: float, most: float, widest: float) -> void:
	var edges := get_theme_stylebox(&"panel").get_minimum_size()
	custom_minimum_size.x = minf(Ui.dp(FOLDED_DP if _folded else WIDTH_DP), widest)
	count_label.visible = widest >= Ui.dp(FOLDED_DP)
	var head := edges.y + _head.get_combined_minimum_size().y
	var need := rows.get_combined_minimum_size().y
	if free != _room and not _folded and head + need > free:
		_fold.call_deferred(true)
	_room = free
	_scroll.custom_minimum_size.y = minf(need, most - head)
	if _folded and head > free:
		visible = false


func _fill() -> void:
	for c in rows.get_children():
		rows.remove_child(c)
		c.queue_free()
	for i in _yours.lines.size():
		var tick := IconButton.make(&"circle", tr("Tick when it is done"), _yours.toggle.bind(i))
		tick.size_dp = TICK_DP
		var line := B.button(tr(_yours.lines[i].text), &"plain", _go.bind(i))
		line.alignment = HORIZONTAL_ALIGNMENT_LEFT
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rows.add_child(B.hbox(&"none", [B.align(tick), B.expand(line)]))


func _go(i: int) -> void:
	if _compact:
		_fold(true)
	_yours.go(i)


func _fold(on: bool) -> void:
	_folded = on
	_yours.changed.emit()


func _put_away() -> void:
	_yours.put_away()
	Snackbar.say(tr("The list is put away"), tr("Undo"), _yours.put_away.bind(false), Snackbar.SHORT)
