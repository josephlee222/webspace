class_name TouchTooltip
extends RefCounted
## Touch has no hover, so a 500 ms hold on an icon button shows its label
## in a bubble above it (K2), and the release does not press the button.
## Mouse users keep the normal hover tooltip.
##
##     TouchTooltip.attach(button)   # IconButton and RoundButton do this

const HOLD := 0.5
const SHOW_FOR := 1.5
const SLOP_DP := 10.0

static var _bubble: PanelContainer
static var _hide_at := 0


## Watches `button` for touch holds. Only screen touches count; tests feed
## InputEventScreenTouch through the button's gui_input signal.
static func attach(button: BaseButton) -> void:
	var state := {down = false, at = Vector2.ZERO, shown = false, serial = 0}
	button.gui_input.connect(func(event: InputEvent) -> void:
		var st := event as InputEventScreenTouch
		var drag := event as InputEventScreenDrag
		if st and st.pressed:
			state.down = true
			state.shown = false
			state.at = st.position
			state.serial += 1
			var serial: int = state.serial
			var ref: WeakRef = weakref(button)  # the button may be freed before the hold ends
			button.get_tree().create_timer(HOLD).timeout.connect(func() -> void:
				var b := ref.get_ref() as BaseButton
				if b and state.down and state.serial == serial and b.tooltip_text != "":
					state.shown = true
					show_for(b)
					Haptics.long_press()
					# The release must not press the button.
					b.disabled = true)
		elif st and not st.pressed:
			state.down = false
			if state.shown:
				_reenable.call_deferred(button)
		elif drag and state.down and drag.position.distance_to(state.at) > Ui.dp(SLOP_DP):
			state.down = false)


static func _reenable(button: BaseButton) -> void:
	if is_instance_valid(button):
		button.disabled = false


## Shows `button`'s tooltip text in a bubble above (or below) it.
static func show_for(button: Control) -> PanelContainer:
	var host := UiStack.host(UiStack.Layer.SNACKBAR)
	if not is_instance_valid(_bubble):
		_bubble = PanelContainer.new()
		_bubble.name = "TouchTooltip"
		_bubble.theme_type_variation = &"TooltipBubble"
		_bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var l := Label.new()
		_bubble.add_child(l)
	if _bubble.get_parent() != host:
		if _bubble.get_parent():
			_bubble.get_parent().remove_child(_bubble)
		host.add_child(_bubble)
	(_bubble.get_child(0) as Label).text = button.tooltip_text.get_slice(" (", 0)
	_bubble.reset_size()
	var r := button.get_global_rect()
	var sz := _bubble.get_combined_minimum_size()
	var vp := button.get_viewport_rect().size
	var pos := Vector2(r.get_center().x - sz.x * 0.5, r.position.y - sz.y - Ui.dp(8))
	if pos.y < 0.0:
		pos.y = r.end.y + Ui.dp(8)
	pos.x = clampf(pos.x, Ui.dp(8), maxf(Ui.dp(8), vp.x - sz.x - Ui.dp(8)))
	_bubble.size = sz
	_bubble.global_position = pos
	Motion.show(_bubble, Motion.Kind.FADE)
	_hide_at = Time.get_ticks_msec() + int(SHOW_FOR * 1000)
	var at := _hide_at
	button.get_tree().create_timer(SHOW_FOR).timeout.connect(func() -> void:
		if is_instance_valid(_bubble) and _hide_at == at:
			Motion.hide(_bubble, Motion.Kind.FADE))
	return _bubble


static func bubble() -> PanelContainer:
	return _bubble if is_instance_valid(_bubble) else null
