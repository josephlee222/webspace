class_name KeyCap
extends Control
## The keys for an input action, drawn as keycaps: "Ctrl" "T" (v0.2 M7-A).
## Menus, the keyboard shortcuts sheet, the interact prompt and answer
## hints all use it, so a key changed in Settings > Controls shows the new
## key everywhere.
##
##     KeyCap.make(["Ctrl", "T"])        # fixed keys
##     KeyCap.parse("Ctrl+Shift+C")      # from a shortcut text
##     KeyCap.for_action(&"jump")        # the action's live binding
##
## for_action() reads the binding through InputRemap when it is shown and
## when the input kind changes (keyboard or gamepad, via InputMode), so a
## gamepad player sees "Pad A" instead of "Space".

## Key names (data: never translated), one cap each.
var keys: PackedStringArray = []:
	set(v):
		keys = v
		accessibility_name = "+".join(v)
		update_minimum_size()
		queue_redraw()
## The InputMap action whose binding is shown; &"" for fixed keys.
var action := &""
## On dark world scrims (ScrimChip) the caps use world colours.
var over_world := false:
	set(v):
		over_world = v
		queue_redraw()

const HEIGHT_DP := 22.0
const PAD_DP := 6.0
const GAP_DP := 4.0
const FILL_ALPHA := 0.9
## The darker bottom edge that makes a cap look pressable.
const EDGE_DP := 2.0


static func make(names: Array) -> KeyCap:
	var k := KeyCap.new()
	k.keys = PackedStringArray(names)
	return k


## "Ctrl+Shift+C" -> Ctrl, Shift, C. A lone "+" stays a key.
static func parse(shortcut: String) -> KeyCap:
	return make(split(shortcut))


static func split(shortcut: String) -> PackedStringArray:
	var out := PackedStringArray()
	if shortcut.strip_edges() == "":
		return out
	for part in shortcut.replace("++", "+Plus").split("+", false):
		out.append("+" if part == "Plus" else part.strip_edges())
	return out


## The live binding of `action`: keyboard, or gamepad after gamepad input.
static func for_action(action_name: StringName) -> KeyCap:
	var k := KeyCap.new()
	k.action = action_name
	k.refresh()
	return k


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # key names


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: update_minimum_size())
	Ui.colors_changed.connect(queue_redraw)
	InputMode.changed.connect(func(_k: InputMode.Kind) -> void: refresh())


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and is_visible_in_tree():
		refresh()  # a remap while hidden


## Reads the action's binding again (after a remap).
func refresh() -> void:
	if action == &"" or not InputMap.has_action(action):
		return
	var slot := InputRemap.Slot.PAD if InputMode.current == InputMode.Kind.PAD else InputRemap.Slot.KEYS
	var e := InputRemap.binding(action, slot)
	if e == null:
		e = InputRemap.binding(action, InputRemap.Slot.KEYS if slot == InputRemap.Slot.PAD else InputRemap.Slot.PAD)
	var names := split(InputRemap.describe(e)) if e else PackedStringArray()
	if names != keys:
		keys = names


func _font() -> Font:
	return get_theme_font(&"font", &"Label")


func _font_size() -> int:
	return get_theme_font_size(&"font_size", &"CaptionLabel")


func _cap_width(key: String) -> float:
	var w := _font().get_string_size(key, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size()).x
	return maxf(w + Ui.dp(PAD_DP) * 2.0, Ui.dp(HEIGHT_DP))


func _get_minimum_size() -> Vector2:
	if keys.is_empty():
		return Vector2.ZERO
	var w := 0.0
	for k in keys:
		w += _cap_width(k)
	w += Ui.dp(GAP_DP) * (keys.size() - 1)
	return Vector2(w, Ui.dp(HEIGHT_DP))


func _draw() -> void:
	var h := Ui.dp(HEIGHT_DP)
	var y0 := (size.y - h) * 0.5
	var fill := Ui.color(&"world_text") if over_world else Ui.color(&"raised")
	var ink := Ui.color(&"overlay") if over_world else Ui.color(&"text")
	var edge := Ui.color(&"border_strong")
	var font := _font()
	var fs := _font_size()
	var x := 0.0
	for k in keys:
		var w := _cap_width(k)
		var cap := StyleBoxFlat.new()
		cap.bg_color = Color(fill, FILL_ALPHA)
		cap.set_corner_radius_all(roundi(Ui.dp(UiTokens.RADIUS_SM - 2)))
		if not over_world:
			cap.border_width_bottom = roundi(Ui.dp(EDGE_DP))
			cap.border_color = edge
		draw_style_box(cap, Rect2(x, y0, w, h))
		var tw := font.get_string_size(k, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var base := y0 + (h - font.get_height(fs)) * 0.5 + font.get_ascent(fs)
		draw_string(font, Vector2(x + (w - tw) * 0.5, base).round(), k, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ink)
		x += w + Ui.dp(GAP_DP)
