class_name Inset
extends MarginContainer
## Padding per side from the spacing tokens (v0.3 M13.1), following UI size.
## Sides are named steps from UiTokens.INSETS, given in CSS order:
##
##     Inset.of(child, &"lg")                  # all four sides
##     Inset.of(child, [&"sm", &"lg"])         # top and bottom, left and right
##     Inset.of(child, [&"none", &"lg", &"xl"]) # top, left and right, bottom
##     Inset.of(child, [&"xs", &"sm", &"md", &"lg"])  # top, right, bottom, left
##
## B.inset() is the same. Use it where a theme Pad (B.pad) can't say it:
## different sides, or no padding on one edge.

## Padding in dp at UI size 1: top, right, bottom, left.
var dp := Vector4.ZERO:
	set(v):
		dp = v
		_apply()


static func of(child: Control, spec: Variant) -> Inset:
	var inset := Inset.new()
	inset.set_sides(spec)
	if child:
		inset.add_child(child)
	return inset


## spec: a step name, or an Array of 1 to 4 step names in CSS order.
func set_sides(spec: Variant) -> Inset:
	dp = sides_dp(spec)
	return self


## The four sides (top, right, bottom, left) a spec stands for, in dp.
## Unknown names count as 0 and are reported.
static func sides_dp(spec: Variant) -> Vector4:
	var names: Array = spec if spec is Array else [spec]
	var v: Array[float] = []
	for n: Variant in names.slice(0, 4):
		if not UiTokens.INSETS.has(StringName(n)):
			push_error("Inset: no spacing step %s (UiTokens.INSETS)" % n)
		v.append(float(UiTokens.INSETS.get(StringName(n), 0)))
	match v.size():
		0:
			return Vector4.ZERO
		1:
			return Vector4(v[0], v[0], v[0], v[0])
		2:
			return Vector4(v[0], v[1], v[0], v[1])
		3:
			return Vector4(v[0], v[1], v[2], v[1])
	return Vector4(v[0], v[1], v[2], v[3])


func _ready() -> void:
	Ui.scale_changed.connect(_on_scale_changed)
	_apply()


func _on_scale_changed(_s: float) -> void:
	_apply()


func _apply() -> void:
	add_theme_constant_override(&"margin_top", roundi(Ui.dp(dp.x)))
	add_theme_constant_override(&"margin_right", roundi(Ui.dp(dp.y)))
	add_theme_constant_override(&"margin_bottom", roundi(Ui.dp(dp.z)))
	add_theme_constant_override(&"margin_left", roundi(Ui.dp(dp.w)))
