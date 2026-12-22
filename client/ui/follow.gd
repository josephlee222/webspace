class_name Follow
extends RefCounted
## Minimum sizes and icons given in dp that follow the UI size: set once,
## they change with Settings > UI size while the control is on the screen, or
## when it comes back to it. `control.custom_minimum_size.y = Ui.dp(48)` keeps
## the size it was made at instead. Screens use the short forms B.width(),
## B.height(), B.size() and B.icon().
##
## A size set by hand later (a layout that measures its room) wins: that
## side is left alone from then on.

## Side to leave as it is.
const KEEP := -1.0

const BLANK := &"blank"

const _SIZE := &"follow_size"  # Vector2 in dp, KEEP per side
const _SET := &"follow_set"  # the custom_minimum_size last written
const _ICON := &"follow_icon"  # [name, dp]


## Keeps `c` at least `w` by `h` dp big; KEEP leaves a side alone.
static func size(c: Control, w: float, h: float) -> void:
	var want: Vector2 = c.get_meta(_SIZE, Vector2(KEEP, KEEP))
	if w != KEEP:
		want.x = w
	if h != KEEP:
		want.y = h
	_tie(c)
	c.set_meta(_SIZE, want)
	c.set_meta(_SET, c.custom_minimum_size)
	_apply_size(c)


## Icon `name` at `dp` on a Button or a TextureRect; &"" for none, BLANK for
## an empty one that keeps its room (an unchecked menu item).
static func icon(c: Control, name: StringName, dp: float) -> void:
	_tie(c)
	c.set_meta(_ICON, [name, dp])
	_apply_icon(c)


static func _tie(c: Control) -> void:
	if c.has_meta(_SIZE) or c.has_meta(_ICON):
		return
	var follow := func(_s := 0.0) -> void:
		if c.has_meta(_SIZE):
			_apply_size(c)
		if c.has_meta(_ICON):
			_apply_icon(c)
	Bind.on(c, Ui.scale_changed, follow)
	c.tree_entered.connect(follow)  # the size may have changed meanwhile


static func _apply_size(c: Control) -> void:
	var want: Vector2 = c.get_meta(_SIZE)
	var last: Vector2 = c.get_meta(_SET)
	var now := c.custom_minimum_size
	for axis in 2:
		if want[axis] == KEEP:
			continue
		if not is_equal_approx(now[axis], last[axis]):
			want[axis] = KEEP  # its owner set it
		else:
			now[axis] = Ui.dp(want[axis])
	c.set_meta(_SIZE, want)
	c.set_meta(_SET, now)
	c.custom_minimum_size = now


static func _apply_icon(c: Control) -> void:
	var spec: Array = c.get_meta(_ICON)
	var texture: Texture2D
	if spec[0] == BLANK:
		texture = Ui.blank_icon(spec[1])
	elif spec[0] != &"":
		texture = Ui.icon(spec[0], spec[1])
	if c is Button:
		(c as Button).icon = texture
	else:
		(c as TextureRect).texture = texture
