class_name SuggestList
extends PanelContainer
## Suggestions under a text field (UI structure plan, S3; was the shell's
## AddressSuggest). The rows come from `source`, so the list knows nothing
## about where they come from: an address field passes its model's
## suggest(), a search field anything else.
##
## `source` is a Callable(text: String, limit: int) -> Array of
## {text, detail, icon, value}: the row's title, a second line ("" for
## none), a Lucide icon name and what `chosen` sends. A row may also carry
## `thumb` (a Texture2D) or `thumb_path` (loaded through `load_thumb`, off
## the main thread), shown as a small picture instead of the icon.
##
## `exclude` (v0.2 M7-A) leaves out the row whose value it equals: a
## space's own address in "Link to another space", the avatar in use.
##
## Up/Down pick a row, Enter or a tap chooses it, Esc closes the list.
## Attach it to a LineEdit (a TextField's `edit`); it places itself under
## the field while the field has focus and text. `inline` puts it in its
## container's layout instead (pushing what is below it down), and
## `wait_for_edit` keeps it shut until the person changes the text, so an
## address shown on open is not "suggested" back to them.

signal chosen(value: String)

const ROWS := 6
## Gap between the field and the list, dp.
const GAP_DP := 6.0
## How long a lost focus waits before closing, so a tap on a row (which
## takes focus first) still lands.
const CLOSE_DELAY := 0.15
## A row picture's size in dp.
const THUMB_DP := 32.0

var source: Callable
## A value never offered ("" for none).
var exclude := ""
## (path: String, done: Callable(Texture2D)) for rows with `thumb_path`.
var load_thumb: Callable
## Opens only once the text was changed since the field took focus.
var wait_for_edit := false
## In the layout (true) or floating under the field (false).
var inline := false:
	set(v):
		inline = v
		top_level = not v
		theme_type_variation = &"SuggestInline" if v else &"Sheet"
		if v:
			size_flags_horizontal = Control.SIZE_EXPAND_FILL
var _edited := false
var field: LineEdit
var list: VBoxContainer
var rows: Array[ListRow] = []
var _values := PackedStringArray()
var _index := -1


func _init() -> void:
	theme_type_variation = &"Sheet"
	visible = false
	top_level = true  # floats above the layout it is declared in
	list = VBoxContainer.new()
	list.theme_type_variation = &"TightVBox"
	add_child(list)


## Hooks `edit`, with `from` as the source when given.
func attach(edit: LineEdit, from := Callable()) -> void:
	field = edit
	if from.is_valid():
		source = from
	edit.text_changed.connect(func(_t: String) -> void:
		_edited = true
		refresh())
	edit.focus_entered.connect(func() -> void:
		_edited = false
		refresh())
	edit.focus_exited.connect(_on_focus_lost)
	edit.gui_input.connect(_on_field_input)
	# The field can still be settling (a sheet sliding in, a rotation).
	edit.resized.connect(func() -> void:
		if visible and not inline:
			_place())


func refresh() -> void:
	var text := field.text.strip_edges() if field else ""
	# Nothing typed: the page around the field shows its own lists.
	if text == "" or not field.has_focus() or not source.is_valid() or wait_for_edit and not _edited:
		close()
		return
	for r in rows:
		list.remove_child(r)
		r.queue_free()
	rows.clear()
	_values.clear()
	_index = -1
	# Rows show data (titles, addresses); a source translates any label itself.
	# One extra, so the list stays ROWS long when one row is excluded.
	for s: Dictionary in source.call(text, ROWS + (1 if exclude != "" else 0)):
		if exclude != "" and String(s.value) == exclude or rows.size() >= ROWS:
			continue
		var thumb: Texture2D = s.get("thumb")
		var path: String = s.get("thumb_path", "")
		var pictured := thumb != null or path != "" and load_thumb.is_valid()
		var r := ListRow.make(s.text, s.get("detail", ""), &"" if pictured else s.get("icon", &""))
		if pictured:
			var pic := B.named(Thumbnail.make(Color(0, 0, 0, 0), UiTokens.RADIUS_SM), "Thumb") as Thumbnail
			pic.custom_minimum_size = Vector2.ONE * Ui.dp(THUMB_DP)
			pic.fallback_icon = s.get("icon", &"box")
			pic.fallback_icon_dp = 16.0
			r.set_leading(pic)
			if thumb:
				pic.texture = thumb
			else:
				pic.loading = true
				load_thumb.call(path, func(tex: Texture2D) -> void:
					if is_instance_valid(pic):
						pic.loading = false
						pic.texture = tex)
		r.tooltip_text = s.value
		r.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # titles and addresses: data
		r.focus_mode = Control.FOCUS_NONE  # typing stays in the field
		r.pressed.connect(_choose.bind(String(s.value)))
		list.add_child(r)
		rows.append(r)
		_values.append(s.value)
	if rows.is_empty():
		close()
		return
	if not inline:
		_place()
	if not visible:
		Motion.show(self, Motion.Kind.FADE if inline else Motion.Kind.POP)


func close() -> void:
	_index = -1
	if visible:
		if inline:
			visible = false  # the layout below moves back up at once
		else:
			Motion.hide(self, Motion.Kind.POP)


func is_open() -> bool:
	return visible and not rows.is_empty()


func _place() -> void:
	var r := field.get_global_rect()
	global_position = Vector2(r.position.x, r.end.y + Ui.dp(GAP_DP))
	size = Vector2(r.size.x, 0)
	custom_minimum_size.x = r.size.x
	reset_size()


func _on_focus_lost() -> void:
	if not is_inside_tree():
		return
	await get_tree().create_timer(CLOSE_DELAY).timeout
	if is_inside_tree() and not (field and field.has_focus()):
		close()


func _on_field_input(event: InputEvent) -> void:
	if not is_open():
		return
	if event.is_action_pressed(&"ui_down"):
		_highlight(mini(_index + 1, rows.size() - 1))
	elif event.is_action_pressed(&"ui_up"):
		_highlight(maxi(_index - 1, -1))
	elif event.is_action_pressed(&"ui_cancel"):
		close()
	elif _index >= 0 and (event.is_action_pressed(&"ui_text_submit") or event.is_action_pressed(&"ui_accept")):
		_choose(_values[_index])
	else:
		return
	field.accept_event()


func _highlight(i: int) -> void:
	_index = i
	for j in rows.size():
		rows[j].theme_type_variation = &"ListRowHover" if j == i else &"ListRow"


func _choose(value: String) -> void:
	close()
	chosen.emit(value)
