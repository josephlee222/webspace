class_name CreatorListFields
extends RefCounted
## The piece inspector's list settings (0.4.0 M23.14): what an NPC says
## (lines), places such as coins and checkpoints (points, each set by
## tapping the world) and a quiz's questions (each with two to four answers
## and the right one). Rows can be added up to the param's max_items and
## removed down to its min_items. Adding or removing rebuilds the inspector
## (fields.rebuild); typing in a row only saves.

const ANSWERS_MIN := 2
const ANSWERS_MAX := 4
const QUESTION_CHARS := 160
const ANSWER_CHARS := 60
const LETTERS := ["A", "B", "C", "D"]

var fields: CreatorParamFields


func _init(f: CreatorParamFields) -> void:
	fields = f


func field(p: Dictionary, title: String, help: String, value: Variant, set_value: Callable) -> Control:
	var items: Array = (value as Array).duplicate(true) if value is Array else []
	var box := B.vbox(&"xs", [Text.heading(title)])
	if help != "":
		box.add_child(Text.wrapped(help, &"caption"))
	var lo := int(p.get("min_items", 1 if p.type != "points" else 0))
	var hi := int(p.get("max_items", 16))
	for i in items.size():
		match String(p.type):
			"lines":
				box.add_child(_line(p, items, i, lo, set_value))
			"points":
				box.add_child(_place(p, items, i, lo, set_value))
			"questions":
				box.add_child(_question(items, i, set_value))
	var add_text := {"lines": tr("Add a line"), "points": tr("Add by tapping"), "questions": tr("Add a question")}
	var add := B.button(add_text[String(p.type)], &"plain", func() -> void: _add(p, items, set_value), &"accent")
	add.icon = Ui.icon(&"map-pin" if p.type == "points" else &"plus", 18)
	add.disabled = items.size() >= hi
	add.name = "Add"
	box.add_child(add)
	return box


func _add(p: Dictionary, items: Array, set_value: Callable) -> void:
	match String(p.type):
		"points":
			fields.model.tools.piece_tool.pick_point(String(p.name), -2)
			return
		"lines":
			items.append("")
		"questions":
			items.append({"q": tr("A new question?"), "answers": [tr("Yes"), tr("No")], "correct": 0})
	set_value.call(items)
	fields.rebuild.call()


func _remove(items: Array, i: int, set_value: Callable) -> void:
	items.remove_at(i)
	set_value.call(items)
	fields.rebuild.call()


func _remove_button(items: Array, i: int, can: bool, set_value: Callable) -> IconButton:
	var b := IconButton.make(&"trash-2", tr("Remove"), func() -> void: _remove(items, i, set_value))
	b.disabled = not can
	return b


func _line(p: Dictionary, items: Array, i: int, lo: int, set_value: Callable) -> Control:
	var f := TextField.new()
	f.text = String(items[i])
	f.placeholder = tr("What they say")
	f.edit.max_length = int(p.get("max_length", 160))
	f.clearable = false
	B.data(f.edit)
	f.text_changed.connect(func(t: String) -> void:
		items[i] = t
		set_value.call(items))
	return B.hbox(&"xs", [B.expand(f), _remove_button(items, i, items.size() > lo, set_value)])


func _place(p: Dictionary, items: Array, i: int, lo: int, set_value: Callable) -> Control:
	var where := B.data(Text.body(CreatorParamFields.point_text(items[i]))) as Label
	var key := String(p.name)
	var move := IconButton.make(&"map-pin", tr("Set by tapping"), func() -> void:
		fields.model.tools.piece_tool.pick_point(key, i))
	return B.hbox(&"xs", [Text.muted("%d" % (i + 1)), B.expand(where), move,
		_remove_button(items, i, items.size() > lo, set_value)])


func _question(items: Array, i: int, set_value: Callable) -> Control:
	var q: Dictionary = items[i] if items[i] is Dictionary else {"q": "", "answers": ["", ""], "correct": 0}
	items[i] = q
	var ask := TextField.new()
	ask.label_text = tr("Question %d") % (i + 1)
	ask.text = String(q.get("q", ""))
	ask.edit.max_length = QUESTION_CHARS
	ask.clearable = false
	B.data(ask.edit)
	ask.text_changed.connect(func(t: String) -> void:
		q["q"] = t
		set_value.call(items))
	var box := B.vbox(&"xxs", [B.hbox(&"xs", [B.expand(ask), _remove_button(items, i, items.size() > 1, set_value)])])
	var answers: Array = q.get("answers", [])
	for k in answers.size():
		box.add_child(_answer(items, q, answers, k, set_value))
	var labels := LETTERS.slice(0, answers.size())
	var right := SegmentedControl.make(labels, clampi(int(q.get("correct", 0)), 0, answers.size() - 1))
	right.selected.connect(func(k: int) -> void:
		q["correct"] = k
		set_value.call(items))
	var add := B.button(tr("Add an answer"), &"plain", func() -> void:
		answers.append("")
		set_value.call(items)
		fields.rebuild.call(), &"accent")
	add.disabled = answers.size() >= ANSWERS_MAX
	box.add_child(B.hbox(&"", [Text.muted(tr("Right answer")), right, B.expand(B.spacer()), add]))
	return B.card(B.inset(box, &"sm"), &"Card")


func _answer(items: Array, q: Dictionary, answers: Array, k: int, set_value: Callable) -> Control:
	var f := TextField.new()
	f.text = String(answers[k])
	f.placeholder = tr("Answer %s") % LETTERS[k]
	f.edit.max_length = ANSWER_CHARS
	f.clearable = false
	B.data(f.edit)
	f.text_changed.connect(func(t: String) -> void:
		answers[k] = t
		set_value.call(items))
	var drop := IconButton.make(&"x", tr("Remove this answer"), func() -> void:
		answers.remove_at(k)
		q["correct"] = clampi(int(q.get("correct", 0)), 0, answers.size() - 1)
		set_value.call(items)
		fields.rebuild.call())
	drop.disabled = answers.size() <= ANSWERS_MIN
	return B.hbox(&"xs", [Text.muted(LETTERS[k]), B.expand(f), drop])
