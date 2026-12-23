class_name CreatorStepsEditor
extends RefCounted
## The If and Then lines editor (docs/pieces.md, docs/game-rules.md): what a
## button, pad or timer does, and a game rule's lines. Each line is a card
## with its kind (a menu of the lines that fit where it stands) and that
## kind's own settings, made by the same controls as the rest of the
## inspector. Lines move up and down and can be removed; what is wrong with
## one is said on its card.

const T := CreatorLines.Part.THEN
const IF := CreatorLines.Part.IF

var fields: CreatorParamFields


func _init(f: CreatorParamFields) -> void:
	fields = f


## The lines of an event of a piece (param `p`, "When pressed"): `value` is
## a list of Then lines or {"if", "then"}.
func field(p: Dictionary, title: String, value: Variant, set_value: Callable) -> Control:
	var ifs: Array = CreatorLibrary.if_lines(value).duplicate(true)
	var then: Array = CreatorLibrary.then_lines(value).duplicate(true)
	var roles := CreatorLines.event_roles(p)
	var save := func(built_again: bool, _tag: String) -> void:
		_lines().settle(T, then, _lines().with_ifs(roles, ifs))
		set_value.call(CreatorLibrary.with_lines(ifs.duplicate(true), then.duplicate(true)))
		if built_again:
			fields.rebuild.call()
	var box := B.vbox(&"md", [Text.heading(title)])
	if not ifs.is_empty() or not then.is_empty():
		box.add_child(part(IF, ifs, roles, Contract.MAX_PIECE_IFS, save))
	else:
		box.add_child(Text.wrapped(tr("Nothing happens yet. Add what happens, in order."), &"caption"))
	box.add_child(part(T, then, _lines().with_ifs(roles, ifs), int(p.get("max_items", Contract.MAX_PIECE_STEPS)), save))
	return box


## A column of `lines` (changed in place) and the button to add one, at most
## `most`. `save.call(built_again, tag)` runs after each change: built_again
## when lines came, went or changed kind, `tag` names the field typed in.
func part(which: CreatorLines.Part, lines: Array, roles: Dictionary, most: int, save: Callable) -> Control:
	var box := B.vbox(&"xs")
	box.name = "If" if which == IF else "Then"
	for i in lines.size():
		box.add_child(_line(which, lines, i, roles, save))
	var add := B.button(tr("Only if…") if which == IF else tr("Add what happens"), &"plain" if which == IF else &"outline",
		Callable(), &"accent" if which == IF else &"neutral")
	B.icon(add, &"plus", 18)
	add.name = "AddIf" if which == IF else "AddStep"
	add.visible = lines.size() < most
	add.pressed.connect(func() -> void:
		var menu := Menu.make(_kinds(which, lines, roles, ""), _word(which, 0))
		menu.picked.connect(func(id: StringName) -> void:
			lines.append(_lines().new_line(which, String(id), roles))
			save.call(true, ""))
		menu.open_at(add))
	box.add_child(add)
	return box


static func _word(which: CreatorLines.Part, i: int) -> String:
	if i > 0:
		return TranslationServer.translate("and")
	return TranslationServer.translate("If") if which == IF else TranslationServer.translate("Then")


func _line(which: CreatorLines.Part, lines: Array, i: int, roles: Dictionary, save: Callable) -> Control:
	var line: Dictionary = lines[i]
	var key := CreatorLines.KEYS[which]
	var def := _lines().def_of(which, line)
	var kind := kind_button(tr(String(def.get("title", line.get(key, "")))), func() -> Array:
		return _kinds(which, lines, roles, String(line.get(key, ""))), _word(which, i),
		func(id: String) -> void:
			if id != line.get(key):
				lines[i] = _lines().new_line(which, id, roles)
				save.call(true, ""))
	var tools: Array = [B.expand(B.align(Text.make(_word(which, i), &"small"), &"fill"))]
	if lines.size() > 1:
		var up := IconButton.make(&"arrow-up", tr("Earlier"), func() -> void: _swap(lines, i, i - 1, save))
		up.disabled = i == 0
		var down := IconButton.make(&"arrow-down", tr("Later"), func() -> void: _swap(lines, i, i + 1, save))
		down.disabled = i == lines.size() - 1
		tools.append_array([up, down])
	tools.append(IconButton.make(&"trash-2", tr("Remove"), func() -> void:
		lines.remove_at(i)
		save.call(true, "")))
	var box := B.vbox(&"sm", [B.hbox(&"none", tools), kind])
	var problem := Text.wrapped("", &"small", &"danger")
	problem.name = "Problem"
	var show_problem := func() -> void:
		var why := _lines().check(which, line, roles)
		problem.text = CreatorGameCheck.sentence(why)
		problem.visible = why != ""
	for f: Dictionary in def.get("fields", []):
		if f.type == "who" and not _pieces().has_game():
			continue
		var fname := String(f.name)
		box.add_child(fields.field(f.merged({roles = roles}), line.get(fname, f.get("default")), func(v: Variant) -> void:
			if f.get("optional", false) and v is String and v == "":
				line.erase(fname)
			else:
				line[fname] = v
			show_problem.call()
			save.call(false, "%s%d.%s" % [key, i, fname])))
	if which == IF:
		var opposite := ToggleRow.new(tr("The opposite"), bool(line.get("not", false)), tr("Holds when this is not so"))
		opposite.name = "Not"
		opposite.toggled.connect(func(on: bool) -> void:
			if on:
				line["not"] = true
			else:
				line.erase("not")
			save.call(false, "%s%d.not" % [key, i]))
		box.add_child(opposite)
	show_problem.call()
	box.add_child(problem)
	var card := B.card(B.inset(box, [&"sm", &"md", &"md", &"md"]), &"Card")
	card.name = "%s%d" % ["If" if which == IF else "Step", i]
	return card


## A button that shows what is chosen and opens the menu of the rest: words on
## the left, wrapped when long, and the arrow on the right.
static func menu_button(text: String, icon := &"chevron-down") -> Button:
	var b := B.button(text, &"outline")
	B.data(b)
	B.icon(b, icon, 18)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return b


## A button that says which kind a line is and opens a menu of the others.
static func kind_button(text: String, items: Callable, title: String, picked: Callable, icon := &"chevron-down") -> Button:
	var b := menu_button(text, icon)
	b.name = "Kind"
	b.pressed.connect(func() -> void:
		var menu := Menu.make(items.call(), title)
		menu.picked.connect(func(id: StringName) -> void: picked.call(String(id)))
		menu.open_at(b))
	return b


## Menu items for the kinds a line may be, `current` checked. Only one If
## line can look for the only team in a zone.
func _kinds(which: CreatorLines.Part, lines: Array, roles: Dictionary, current: String) -> Array:
	var items: Array = []
	var defs := _lines().defs(which)
	var finds := lines.any(func(l: Variant) -> bool: return _lines().def_of(IF, l).has("side"))
	for name in _lines().offered(which, roles):
		if which == IF and finds and (defs[name] as Dictionary).has("side") and name != current:
			continue
		items.append({id = StringName(name), text = tr(String(defs[name].title)), checked = name == current})
	return items


func _pieces() -> CreatorPieces:
	return fields.model.tools.pieces


func _lines() -> CreatorLines:
	return fields.model.tools.game.lines


func _swap(lines: Array, a: int, b: int, save: Callable) -> void:
	if b < 0 or b >= lines.size():
		return
	var t: Variant = lines[a]
	lines[a] = lines[b]
	lines[b] = t
	save.call(true, "")
