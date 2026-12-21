class_name TransitionCurtain
extends ColorRect
## The curtain between spaces (v0.3 M16.8): closes over the world when a
## space starts opening another and opens on the new one once it is drawn.
## A portal's style picks how (Contract.PORTAL_TRANSITIONS: fade, iris, warp,
## white, ink) with use(); everything else fades. Reduce motion makes every
## kind a fade. One full-screen shader; `color` is the colour it closes to.
##
##     curtain.use("iris")
##     curtain.close()   # ... the load ...
##     curtain.open()

## In the shader's order.
const KINDS := Contract.PORTAL_TRANSITIONS
const SHADER := preload("res://ui/kit/transition_curtain.gdshader")
## Seconds to close and to open: a fade, and the shaped kinds.
const FADE_S := Motion.SLOW
const SHAPED_S := 0.55

## The kind the next close() plays (use()), and the one playing until the
## curtain is open again.
var kind := "fade"
## 0 (open) to 1 (closed).
var cover := 0.0:
	set(v):
		cover = clampf(v, 0.0, 1.0)
		_mat.set_shader_parameter(&"cover", cover)

var _mat := ShaderMaterial.new()
var _tween: Tween
var _closing := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat.shader = SHADER
	material = _mat
	visible = false
	resized.connect(_on_resized)


## The next close() plays `name` (a PortalStyle transition) in `tint`;
## anything else, or "", fades.
func use(name: String, tint := PortalStyle.DEFAULT_COLOR) -> void:
	kind = name if name in KINDS else "fade"
	_mat.set_shader_parameter(&"accent", tint)


## The kind that actually plays: Reduce motion fades.
func playing_kind() -> String:
	return "fade" if Motion.reduce_motion else kind


## Closed or closing over the world.
func is_closing() -> bool:
	return visible and _closing


## Closes over the world (from where it is).
func close(seconds := -1.0) -> void:
	_closing = true
	_play(1.0, seconds)


## Closed at once (the start page sits on it).
func close_now() -> void:
	_stop()
	_closing = true
	_apply_kind()
	cover = 1.0
	visible = true


## Opens on the world, then hides and goes back to fading.
func open(seconds := -1.0) -> void:
	if not visible:
		_stop()
		_reset()
		return
	_closing = false
	_play(0.0, seconds)


func _play(to: float, seconds: float) -> void:
	_stop()
	_apply_kind()
	visible = true
	if seconds < 0.0:
		seconds = FADE_S if playing_kind() == "fade" else SHAPED_S
	if Motion.reduce_motion:
		seconds = minf(seconds, FADE_S)
	seconds *= absf(to - cover)
	if seconds <= 0.0:
		_arrive(to)
		return
	_tween = create_tween()
	_tween.tween_property(self, "cover", to, seconds).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tween.tween_callback(_arrive.bind(to))


func _arrive(to: float) -> void:
	cover = to
	if to <= 0.0:
		_reset()


func _reset() -> void:
	visible = false
	_closing = false
	cover = 0.0
	kind = "fade"


func _stop() -> void:
	if _tween:
		_tween.kill()
		_tween = null


func _apply_kind() -> void:
	_mat.set_shader_parameter(&"kind", KINDS.find(playing_kind()))


func _on_resized() -> void:
	_mat.set_shader_parameter(&"aspect", size.x / maxf(size.y, 1.0))
