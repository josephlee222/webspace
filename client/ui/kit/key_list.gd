class_name KeyList
extends VBoxContainer
## What each key does, as rows (0.4.0 M26.30, K10): the words on the left,
## the keys as KeyCaps on the right. A row names keys outright ("Shift",
## "Middle-drag"), follows an action's live binding (a key changed in
## Settings > Controls shows the new one), parses a shortcut ("Ctrl+T"),
## shows a range ("1 … 0"), or says it in words (the mouse). Build keys and
## Keyboard shortcuts use it, so both read the same way. With a title, a
## caption SectionHeader heads it (one group).
##
##     var keys := KeyList.make(tr("Moving"))
##     keys.add_action(tr("Jump"), &"jump")
##     keys.add_keys(tr("Pan"), ["Shift", tr("Middle-drag")])
##     keys.add_range(tr("Colours"), "1", "0")

## Words told in place of keys take this many times the label's width.
const TEXT_RATIO := 2.5

var header: SectionHeader


## `title` is translated ("" for none).
static func make(title := "") -> KeyList:
	var k := KeyList.new()
	if title != "":
		k.header = SectionHeader.make(title, "", "", Callable(), &"caption")
		k.add_child(k.header)
		k.move_child(k.header, 0)
	return k


func _init() -> void:
	name = "KeyList"
	B.spacing(self, &"xs")


## A row with these keys, as named (translate words such as "Click").
func add_keys(label: String, names: Array) -> KeyCap:
	return _add(label, KeyCap.make(names)) as KeyCap


## A row with an action's live binding (InputRemap).
func add_action(label: String, action: StringName) -> KeyCap:
	return _add(label, KeyCap.for_action(action)) as KeyCap


## A row with a shortcut as written in the command table ("Ctrl+Shift+T").
func add_shortcut(label: String, shortcut: String) -> KeyCap:
	return _add(label, KeyCap.parse(shortcut)) as KeyCap


## A row for a run of keys: `from` … `to` ("1" … "0": the colours).
func add_range(label: String, from: String, to: String) -> KeyCap:
	return _add(label, KeyCap.make([from, "…", to])) as KeyCap


## A row that says how in words (the mouse: "Drag with the right button"),
## wrapped on the right. `how` is data that is already translated.
func add_text(label: String, how: String) -> Label:
	var l := B.expand(B.data(Text.wrapped(how, &"small"))) as Label
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l.size_flags_stretch_ratio = TEXT_RATIO
	return _add(label, l) as Label


## The rows' labels and their keys, in order (tests, the gallery).
func rows() -> Array[HBoxContainer]:
	var out: Array[HBoxContainer] = []
	for c in get_children():
		if c is HBoxContainer and c != header:
			out.append(c)
	return out


func _add(label: String, keys: Control) -> Control:
	var l := B.expand(Text.make(label)) as Label
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	keys.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(B.hbox(&"", [l, keys]))
	return keys
