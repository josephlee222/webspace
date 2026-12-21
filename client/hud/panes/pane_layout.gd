class_name PaneLayout
extends RefCounted
## A pane document's layout fields (v0.3 M13.22) applied to the controls
## PaneDocumentView builds for its blocks: `pad`, `align`, `width`, `style`
## on every block, `gap` on rows, columns and the document, `valign` on
## rows. Sizes are spacing steps (UiTokens.PANE_STEPS), never pixels, so a pane
## looks the same at every UI size, on the wall and in its sheet. Values
## the parser refused arrive empty and leave the block as it was.

## Gap between blocks when a document, row or column names none.
const DEFAULT_GAP := &"lg"
## Padding inside a block's surface when it names none.
const SURFACE_PAD := &"lg"
## A block style's tone: its surface (ThemeBuilder.surface_type) and a
## badge's colour.
const STYLE_TONES := {"card": &"neutral", "accent": &"accent", "warning": &"warn"}
const BADGE_TONES := {"plain": &"neutral", "card": &"neutral", "accent": &"accent", "warning": &"warn"}
const BADGE_TONE := &"accent"
## A button's look from its `style` (v0.3.1): accent (the default) is the
## main action, plain a secondary one (outlined), warning a risky one.
## As [look, tone] (UiTokens.button_type).
const BUTTON_LOOKS := {"plain": [&"outline", &"neutral"], "card": [&"outline", &"neutral"], "warning": [&"outline", &"danger"]}
const BUTTON_LOOK := [&"filled", &"accent"]
## An NPC's answers (a "dialogue" pane, 0.4.0 M26.11) are peers: one look
## for the row, warning buttons aside.
const ANSWER_LOOK := [&"tonal", &"accent"]
## An image block's height.
const IMAGE_DP := 120.0
## Blocks whose `style` is their own look, not a surface behind them.
const SELF_STYLED := ["badge", "button"]
const ALIGNS := {
	"start": Control.SIZE_SHRINK_BEGIN, "center": Control.SIZE_SHRINK_CENTER,
	"end": Control.SIZE_SHRINK_END, "fill": Control.SIZE_FILL,
	"top": Control.SIZE_SHRINK_BEGIN, "bottom": Control.SIZE_SHRINK_END,
}
const TEXT_ALIGNS := {
	"start": HORIZONTAL_ALIGNMENT_LEFT, "center": HORIZONTAL_ALIGNMENT_CENTER,
	"end": HORIZONTAL_ALIGNMENT_RIGHT, "fill": HORIZONTAL_ALIGNMENT_FILL,
}
## Blocks whose `align` lines up their text instead of moving the block.
const TEXT_KINDS := ["heading", "text"]
## Blocks that keep their own width in a row instead of sharing it.
const FIXED_IN_ROW := ["countdown", "spacer", "badge", "icon", "stepper", "rating"]
## Icons the app bundles for spaces' panes only (docs/panes.md lists them
## with the rest of the set), by what they show: no screen of the app uses
## them, so they must stay listed here.
const SPACE_ICONS := {
	"Coins": &"coins", "Water": &"droplets", "Flag": &"flag", "Leaf": &"leaf", "Sprout": &"sprout",
	"Timer": &"timer", "Trophy": &"trophy", "Hammer": &"hammer", "Gem": &"gem", "News": &"newspaper",
	"Noodles": &"soup", "Ticket": &"ticket", "Train": &"train-front", "Power": &"zap", "Calendar": &"calendar",
}
## The smallest share a block without `width` keeps in a row where others
## have one.
const MIN_SHARE := 0.05


## The kit spacing step for a pane's step name (default lg): "xxl" is 2xl.
static func step(pane_step: String) -> StringName:
	return UiTokens.PANE_STEPS.get(StringName(pane_step if pane_step != "" else DEFAULT_GAP), DEFAULT_GAP)


## A button's [look, tone] from its `style` (default filled accent). In a
## dialogue (`answers`) every button but a warning one is an answer.
static func button_look(block: Dictionary, answers := false) -> Array:
	var style := String(block.get("style", ""))
	if answers and style in ["", "plain"]:
		return ANSWER_LOOK
	return BUTTON_LOOKS.get(style, BUTTON_LOOK)


## Gives buttons without a `style` their default look (v0.3.1 X4): in a row
## the first button is the accent one and the buttons after it "plain", so
## a row such as Buy · Sell · Bye has one main action. Buttons alone on
## their line stay accent. Walks every row, column and each in `blocks`
## (a parsed document's, changed in place).
static func default_button_styles(blocks: Array) -> void:
	for block: Dictionary in blocks:
		var kids: Array = block.get("children", [])
		if block.get("kind", "") == "row":
			var buttons := 0
			for child: Dictionary in kids:
				if child.get("kind", "") != "button":
					continue
				if buttons > 0 and String(child.get("style", "")) == "":
					child["style"] = "plain"
				buttons += 1
		default_button_styles(kids)


## A badge's colour from its `style` (default the accent).
static func badge_tone(block: Dictionary) -> StringName:
	return BADGE_TONES.get(block.get("style", ""), BADGE_TONE)


## `block`'s control `c` with its text alignment, padding and surface, set
## where it sits, and outside a row (`in_row` false) given its `width` of
## the line. Returns what to add to the parent: `c` or a wrapper.
static func laid_out(block: Dictionary, c: Control, in_row: bool) -> Control:
	var align: String = block.get("align", "")
	var text_block: bool = block.kind in TEXT_KINDS
	if text_block and align != "":
		c.set(&"horizontal_alignment", TEXT_ALIGNS[align])
	var out := _surfaced(block, c)
	if align != "" and not text_block:
		out.size_flags_horizontal = ALIGNS[align] | (out.size_flags_horizontal & Control.SIZE_EXPAND)
	var share: float = block.get("width", 0.0)
	if in_row or share <= 0.0 or share >= 1.0:
		return out
	return _share_of_line(out, share, align)


## The share of a row each child without `width` gets: what the others
## leave, split evenly (1.0 when no child names a width).
static func rest_share(children: Array) -> float:
	var given := 0.0
	var open := 0
	for child: Dictionary in children:
		if child.kind in FIXED_IN_ROW:
			continue
		var w: float = child.get("width", 0.0)
		given += w
		open += 1 if w <= 0.0 else 0
	return maxf((1.0 - given) / maxi(open, 1), MIN_SHARE) if given > 0.0 else 1.0


## The share of a row no child takes: where every sharing child names a
## `width` and they add up to less than 1 (the row then ends with empty
## space, so a lone `"width": 0.4` button really is 40 % wide).
static func leftover_share(children: Array) -> float:
	var given := 0.0
	for child: Dictionary in children:
		if child.kind in FIXED_IN_ROW:
			continue
		var w: float = child.get("width", 0.0)
		if w <= 0.0:
			return 0.0
		given += w
	return maxf(1.0 - given, 0.0) if given > 0.0 else 0.0


## How a row places its blocks up and down: its own `valign`, else at the
## top when a countdown ring shares the row (v0.4.0 R.22), so a question
## that wraps reads down from beside the ring instead of growing past the
## row's top and bottom.
static func row_valign(block: Dictionary) -> String:
	var v: String = block.get("valign", "")
	if v != "":
		return v
	for child: Dictionary in block.get("children", []):
		if child.get("kind", "") == "countdown":
			return "start"
	return ""


## `child`'s control laid out for a row: countdowns, spacers, badges,
## icons and steppers keep their width; the rest share it by `width` (or `rest`), placed
## in their share by `align`, and up and down by the row's `valign`.
static func place_in_row(child: Dictionary, c: Control, rest: float, valign: String) -> Control:
	if child.kind == "spacer":
		c.custom_minimum_size = Vector2(c.custom_minimum_size.y, 0.0)  # a gap across
	var out := laid_out(child, c, true)
	if not child.kind in FIXED_IN_ROW:
		var align: String = child.get("align", "")
		var place: int = ALIGNS[align] if align != "" and not child.kind in TEXT_KINDS else Control.SIZE_FILL
		out.size_flags_horizontal = Control.SIZE_EXPAND | place
		var w: float = child.get("width", 0.0)
		out.size_flags_stretch_ratio = w if w > 0.0 else rest
	if valign != "":
		out.size_flags_vertical = ALIGNS[valign]
	return out


## `c` padded, on a surface when the block has a `style` (a badge's style
## is its colour, a button's its look).
static func _surfaced(block: Dictionary, c: Control) -> Control:
	var pad: PackedStringArray = block.get("pad", PackedStringArray())
	var style: String = block.get("style", "")
	var surface := &""
	if STYLE_TONES.has(style) and not block.kind in SELF_STYLED:
		surface = ThemeBuilder.surface_type(STYLE_TONES[style])
	if surface == &"" and pad.is_empty():
		return c
	var sides: Array = [SURFACE_PAD]
	if not pad.is_empty():
		sides = Array(pad).map(func(n: String) -> StringName: return step(n))
	var out: Control = B.inset(c, sides)
	out.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if surface != &"":
		out = B.card(out, surface)
		out.mouse_filter = Control.MOUSE_FILTER_IGNORE
	out.size_flags_horizontal = c.size_flags_horizontal
	out.size_flags_vertical = c.size_flags_vertical
	out.name = String(c.name) + "Box"
	return out


## `out` across `share` of the line, placed by `align` (spacers either side).
static func _share_of_line(out: Control, share: float, align: String) -> HBoxContainer:
	var line := B.hbox(&"none")
	line.name = String(out.name) + "Line"
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	B.expand(out).size_flags_stretch_ratio = share
	var before := 0.0 if align in ["", "start", "fill"] else (1.0 - share) * (0.5 if align == "center" else 1.0)
	for part: float in [before, 1.0 - share - before]:
		var room := B.spacer()
		room.size_flags_stretch_ratio = maxf(part, 0.001)
		room.visible = part > 0.0
		line.add_child(room)
	line.add_child(out)
	line.move_child(out, 1)
	return line


## A stepper block's control (v0.3.1): its number lives in the model
## (input.<name>), so a refresh never resets it.
static func stepper(model: PaneModel, block: Dictionary, interactive: bool) -> Stepper:
	var n := model.input(block.name, block.number)
	var s := Stepper.make(int(block.low), int(block.high), n, String(block.name).capitalize())
	s.set_interactive(interactive)
	s.value_changed.connect(func(v: int) -> void: model.set_input(block.name, v))
	return s


## A rating block's stars (0.4.0) as the room says: `selected` filled,
## pressable while `enabled` holds (and on the sheet, not the wall).
static func show_rating(stars: RatingStars, model: PaneModel, block: Dictionary, interactive: bool) -> void:
	stars.set_interactive(interactive and model.truthy(String(block.get("enabled", ""))))
	stars.set_value(model.rating(block))


## An image or slides block's picture (fitted inside, IMAGE_DP high).
static func picture() -> Thumbnail:
	var pic := Thumbnail.make()
	pic.fit = Thumbnail.Fit.CONTAIN
	pic.fallback_icon = &"image"
	pic.custom_minimum_size.y = Ui.dp(IMAGE_DP)
	B.expand(pic, true)
	return pic


static func show_picture(pic: Thumbnail, tex: Texture2D) -> void:
	if tex != pic.texture:
		pic.texture = tex
