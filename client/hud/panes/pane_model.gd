class_name PaneModel
extends ScreenModel
## One pane's document filled in with the room's values (v0.2 M11-A): what
## PaneDocumentView draws on the wall and in the sheet.
##
## A document (WebspacePane.parse()["document"]) is a tree of blocks whose
## text holds {{bindings}}: data.x (this pane's data from the room), vars.x
## (the room's variables), state.x (a state machine's state) and me.x (this
## visitor's player variables). Values are filled in here, never
## evaluated: a binding is a path, not an expression. All filled text
## together is cut at MAX_TEXT bytes, as the document's own text is.
##
## Steppers (v0.3.1) hold numbers in the app, input.x, that buttons send:
## "value": "{{input.amount}}". They start again when the pane is hidden.
##
## Game panes (v0.3 M18.5): an `each` block repeats its blocks for the
## items of a list (at most MAX_EACH), and inside it the item's name
## (`item`, or its `as`) binds too: {{item}}, {{item.crop}}. `if` on any
## block and `enabled` on buttons and choices are conditions: a binding,
## or "!" and one (truthy()).
##
## The model knows the room only through SpaceLogic; tests give it a
## stand-in `source` with the same few methods.

## Bytes of filled text per pane.
const MAX_TEXT := 4096
## Rows a table shows.
const MAX_ROWS := 20
const MAX_CHOICES := 4
## Bytes of a button's value (the room refuses more).
const MAX_VALUE := 64
## Items an each block shows (the server and core say the same).
const MAX_EACH := 32
const ELLIPSIS := "…"
## Shown for a binding with no value yet (offline, before the room speaks).
const MISSING := "–"

## The pane's name in logic.json.
var name := ""
## The parsed document; {} until it is loaded (or when it failed).
var document := {}
## Why the document is missing, for the sheet ("" while loading).
var problem := ""
## SpaceLogic, or a stand-in: pane_state(name), vars, machines, timers,
## my_vars(), press_pane(pane, button, value), status_note().
var source: Object
## Server time now, in ms (RoomConnection.get_server_time_ms); local
## time when there is no room.
var clock := func() -> int: return int(Time.get_unix_time_from_system() * 1000.0)
## path -> Texture2D or null; asks for the image when it is not loaded
## (SpacePanes.image). Unset: images show their placeholder.
var images := Callable()
## logic.json's look for it (v0.3 M17.11): "" or "dialogue", and a
## dialogue's NPC (its logic name, "" for none).
var style := ""
var npc := ""
## {visible, data, personal}: the room's word on this pane.
var state := {visible = false, data = {}, personal = false}

## Stepper name -> its number now (input.x).
var inputs := {}

var _budget := MAX_TEXT
## The items of the each blocks being filled: [[name, value]...], innermost last.
var _locals: Array = []


static func make(pane_name: String, logic: Object) -> PaneModel:
	var m := PaneModel.new()
	m.name = pane_name
	m.source = logic
	m.refresh()
	return m


## A dialogue pane's speaker: its NPC's name ("" for none).
func speaker() -> String:
	if npc == "" or source == null or not source.has_method(&"npc_title"):
		return ""
	return source.npc_title(npc)


## The speaker's picture, or null (not captured yet: refresh() again on
## SpaceNpcs.portrait_ready).
func speaker_portrait() -> Texture2D:
	if npc == "" or source == null or not source.has_method(&"npc_portrait"):
		return null
	return source.npc_portrait(npc)


func set_document(doc: Dictionary, why := "") -> void:
	document = doc
	PaneLayout.default_button_styles(doc.get("blocks", []))
	problem = why
	notify_changed()


## Reads the room's state again (SpaceLogic.panes_changed).
func refresh() -> void:
	if source and source.has_method(&"pane_state"):
		state = source.pane_state(name)
	if not is_visible():
		inputs.clear()
	var def: Variant = source.get(&"def") if source else null
	if def is LogicDef and (def as LogicDef).panes.has(name):
		style = def.panes[name].style
		npc = def.panes[name].npc
	notify_changed()


func is_visible() -> bool:
	return bool(state.get("visible", false))


func is_personal() -> bool:
	return bool(state.get("personal", false))


func blocks() -> Array:
	return document.get("blocks", [])


## The blocks to show in the sheet, whose header already names the pane: a
## first block that only repeats the document's title (a heading of the
## same text, maybe in a row beside an icon, as a wall pane opens with)
## is left out there, with a plain divider under it. On the wall it stays:
## it is the pane's only title.
##
## `pinned` (v0.3.1): only the blocks pinned to the bottom ("pin":
## "bottom"), which the sheet keeps in its footer; without it, the rest.
func sheet_blocks(pinned := false) -> Array:
	var all := blocks().filter(func(b: Dictionary) -> bool: return (String(b.get("pin", "")) != "") == pinned)
	if pinned or all.is_empty() or not repeats_title(all[0]):
		return all
	var skip := 1
	if all.size() > 1 and _kind(all[1]) == "divider" and String(all[1].get("text", "")) == "" \
			and String(all[1].get("if", "")) == "":
		skip = 2
	return all.slice(skip)


## True when a parsed `block` says nothing but the document's title: a
## heading with the same template, alone or in a row with icons, dividers
## and spacers, and no `if` (a heading that comes and goes is content).
func repeats_title(block: Dictionary) -> bool:
	var t := String(document.get("title", "")).strip_edges()
	if t == "" or String(block.get("if", "")) != "":
		return false
	match _kind(block):
		"heading":
			return String(block.get("text", "")).strip_edges() == t
		"row":
			var headings := 0
			for part: Variant in block.get("children", []):
				var kind := _kind(part)
				if kind == "heading" and repeats_title(part):
					headings += 1
				elif not kind in ["icon", "divider", "spacer"] or String(part.get("if", "")) != "":
					return false
			return headings == 1
	return false


static func _kind(block: Variant) -> String:
	return String(block.get("kind", "")) if block is Dictionary else ""


## Starts a fill: views call this before reading a document's text, so the
## MAX_TEXT budget counts each refresh once.
func begin() -> void:
	_budget = MAX_TEXT


## The document's title, filled ("" for none).
func title() -> String:
	return fill(String(document.get("title", "")))


## `template` with its {{bindings}} filled, within the text budget.
## `markdown`: values are escaped so they show as written (a name with
## "*" in it stays a name).
func fill(template: String, markdown := false) -> String:
	return _spend(_fill(template, markdown))


func _fill(template: String, markdown := false) -> String:
	var out := ""
	var at := 0
	while true:
		var open := template.find("{{", at)
		if open < 0:
			break
		var close := template.find("}}", open + 2)
		if close < 0:
			break
		out += template.substr(at, open - at)
		var got: Variant = value(template.substr(open + 2, close - open - 2).strip_edges())
		var v := MISSING if got == null else text_of(got)
		out += MarkdownText.escape_markdown(v) if markdown else v
		at = close + 2
	out += template.substr(at)
	return out


## The value at a binding path, or null.
func value(path: String) -> Variant:
	var dot := path.find(".")
	var root := path.left(dot) if dot >= 0 else path
	var key := path.substr(dot + 1) if dot >= 0 else ""
	for i in range(_locals.size() - 1, -1, -1):
		if _locals[i][0] == root:
			var item: Variant = _locals[i][1]
			if dot < 0:
				return item
			return (item as Dictionary).get(key) if item is Dictionary else null
	if dot < 0 or (source == null and root != "input"):
		return null
	match root:
		"data":
			return (state.get("data", {}) as Dictionary).get(key)
		"vars":
			return (source.vars as Dictionary).get(key)
		"state":
			return (source.machines as Dictionary).get(key)
		"me":
			return (source.my_vars() as Dictionary).get(key)
		"input":
			return inputs.get(key)
	return null


## A stepper's number: `start` until the visitor changes it.
func input(input_name: String, start: float) -> int:
	if not inputs.has(input_name):
		inputs[input_name] = float(start)
	return int(inputs[input_name])


## A stepper changed: buttons that read {{input.x}} fill again.
func set_input(input_name: String, n: int) -> void:
	inputs[input_name] = float(n)
	notify_changed()


## A value as text: whole numbers without ".0", lists and objects as JSON.
static func text_of(v: Variant) -> String:
	if v == null:
		return ""
	if v is float:
		return str(int(v)) if is_equal_approx(v, roundf(v)) and absf(v) < 1e15 else String.num(v, 3)
	if v is bool:
		return "true" if v else "false"
	if v is Array or v is Dictionary:
		return JSON.stringify(v).left(MAX_VALUE * 4)
	return str(v)


## A condition (a block's `if`, a button's `enabled`): true when its
## binding is true, a non-zero number, non-empty text or a non-empty list;
## "!" turns it round. "" (no condition) is true.
func truthy(condition: String) -> bool:
	if condition == "":
		return true
	var negate := condition.begins_with("!")
	return is_true(value(condition.trim_prefix("!"))) != negate


## A value read as a condition: true, a non-zero number, non-empty text or
## a non-empty list (HUD chips' `if` reads values the same way).
static func is_true(v: Variant) -> bool:
	if v is bool:
		return v
	if v is float or v is int:
		return v != 0
	if v is String or v is Array or v is Dictionary:
		return not v.is_empty()
	return false


## An each block's items now (a list, or an object's values), at most MAX_EACH.
func each_items(block: Dictionary) -> Array:
	var v: Variant = value(block.text)
	if v is Dictionary:
		v = (v as Dictionary).values()
	return (v as Array).slice(0, MAX_EACH) if v is Array else []


## Fills inside an each block's item: its name binds to `item` until leave().
func enter(item_name: String, item: Variant) -> void:
	_locals.append([item_name, item])


func leave() -> void:
	_locals.pop_back()


## A number binding (progress), 0 when it is not a number.
func number(path: String) -> float:
	var v: Variant = value(path)
	return float(v) if v is float or v is int else 0.0


## A progress block's 0..1.
func progress(block: Dictionary) -> float:
	var v := number(block.text)
	var of := number(block.value) if block.value != "" else 1.0
	return clampf(v / of, 0.0, 1.0) if of > 0.0 else 0.0


## A choices block's answers: [{text, value, state: ChoiceButton.State}].
func choices(block: Dictionary) -> Array:
	var items: Variant = value(block.text)
	var out := []
	if not items is Array:
		return out
	var selected := text_of(value(block.selected)) if block.selected != "" else ""
	var correct := text_of(value(block.correct)) if block.correct != "" else ""
	for item: Variant in (items as Array).slice(0, MAX_CHOICES):
		var text := text_of(item.get("text")) if item is Dictionary else text_of(item)
		var val := text_of(item.get("value", item.get("text"))) if item is Dictionary else text
		val = _cut_bytes(val, MAX_VALUE)
		var st := ChoiceButton.State.NORMAL
		if correct != "":
			st = ChoiceButton.State.RIGHT if val == correct else (
					ChoiceButton.State.WRONG if val == selected else ChoiceButton.State.DIMMED)
		elif selected != "" and val == selected:
			st = ChoiceButton.State.CHOSEN
		out.append({text = _spend(text), value = val, state = st})
	return out


## A rating block's filled stars (0.4.0): its `selected` binding as a
## whole number within 0..of, 0 when unbound or not a number.
func rating(block: Dictionary) -> int:
	var path: String = block.get("selected", "")
	var v: Variant = value(path) if path != "" else null
	if v is String and (v as String).is_valid_float():
		v = float(v)
	return clampi(int(roundf(float(v))), 0, int(block.number)) if v is float or v is int else 0


## True once a choices block's right answer is shown: no more picking.
func revealed(block: Dictionary) -> bool:
	return block.correct != "" and text_of(value(block.correct)) != ""


## A table block's rows (cells as text), at most MAX_ROWS.
func rows(block: Dictionary) -> Array:
	var items: Variant = value(block.text)
	var out := []
	if not items is Array:
		return out
	var cols: Array = block.items
	for item: Variant in (items as Array).slice(0, MAX_ROWS):
		var cells := []
		for i in cols.size():
			var cell: Variant = null
			if item is Dictionary:
				cell = item.get(cols[i])
			elif item is Array and i < item.size():
				cell = item[i]
			cells.append(_spend(text_of(cell)))
		out.append(cells)
	return out


## A countdown block now: {left: seconds, fraction: 0..1, running}.
func countdown(block: Dictionary) -> Dictionary:
	var timer: Dictionary = (source.timers as Dictionary).get(block.text, {}) if source else {}
	var running := bool(timer.get("running", false))
	var left := 0.0
	if running:
		left = maxf(0.0, float(int(timer.get("end_ms", 0)) - int(clock.call())) / 1000.0)
	var total: float = block.number
	return {left = left, fraction = clampf(left / total, 0.0, 1.0) if total > 0.0 else 0.0, running = running}


## Seconds left as the ring shows them: "42", "1:05".
static func countdown_text(left: float) -> String:
	var s := ceili(left)
	return "%d:%02d" % [floori(s / 60.0), s % 60] if s >= 60 else str(s)


## The image a slides block shows now: the same one for everyone (from the
## room's clock), "" for none.
func slide(block: Dictionary) -> String:
	var items: Array = block.items
	if items.is_empty():
		return ""
	var seconds: float = maxf(block.number, 1.0)
	var i := int(floorf(float(clock.call()) / 1000.0 / seconds)) % items.size()
	return image_path(String(items[i]))


## An image block's file, with a binding filled in.
func image_path(template: String) -> String:
	if not template.begins_with("{{"):
		return template
	var path := _fill(template).strip_edges()
	return "" if path == MISSING else path


## The texture of a space file, or null while it loads (or if it can't).
func image(path: String) -> Texture2D:
	return images.call(path) if images.is_valid() and path != "" else null


## A button block pressed: the room gets pane.button. False when it can't
## hear it (`note()` says why).
func press(button: String, button_value := "") -> bool:
	if source == null:
		return false
	return source.press_pane(name, button, _cut_bytes(button_value, MAX_VALUE))


## Why pressing does nothing now ("" when it works).
func note() -> String:
	return source.status_note() if source and source.has_method(&"status_note") else ""


func _spend(text: String) -> String:
	if _budget <= 0:
		return ""
	var size := text.to_utf8_buffer().size()
	if size <= _budget:
		_budget -= size
		return text
	var cut := _cut_bytes(text, maxi(_budget - 3, 0)) + ELLIPSIS
	_budget = 0
	return cut


static func _cut_bytes(text: String, limit: int) -> String:
	if text.to_utf8_buffer().size() <= limit:
		return text
	var bytes := text.to_utf8_buffer().slice(0, limit)
	var s := bytes.get_string_from_utf8()
	# A cut inside a character gives "": step back until it decodes.
	while s == "" and bytes.size() > 0:
		bytes = bytes.slice(0, bytes.size() - 1)
		s = bytes.get_string_from_utf8()
	return s
