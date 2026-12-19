extends Node
## App animations (plan M6.15), registered as the `Motion` autoload.
##
## Panels, sheets, menus and cards call Motion.show / Motion.hide instead of
## setting `visible`, so every screen moves the same way and Reduce motion
## works everywhere. Tweens animate only modulate, scale and position, never
## size or anchors, so nothing re-lays out during an animation, and Motion
## itself runs no per-frame script.
##
## Things that appear ease out (Ease.EMPHASIZED, sheets with a light
## Ease.SPRING); things that leave ease in (Ease.EXIT) and run about a third
## shorter. A new call on a node interrupts its running animation. Nothing
## blocks input while it animates.
##
## Motion 2 (v0.3 M13-B) adds page(), crossfade() with a shift, hero(),
## stagger(), drag() and settle() for sheets that follow a finger, count()
## and burst(). Reduce motion turns every kind into a short fade and
## switches off hero flights, staggers and bursts.

## Reduce motion was turned on or off.
signal reduce_motion_changed(on: bool)

## Durations in seconds (motion spec).
const FAST := 0.12
const STANDARD := 0.2
const SLOW := 0.32
## Reduce motion: every kind becomes a fade this long.
const REDUCED := 0.1
## Leaving runs this fraction of the entering time.
const EXIT_FACTOR := 0.67

## Page push and pop on phones slide by the page's width; elsewhere pages
## cross-fade with a shift this long (dp). The page left behind moves this
## fraction of the width the other way (phones).
const PAGE_SHIFT_DP := 8.0
const PAGE_PARALLAX := 0.3
## Tab content shifts this far towards the tab that was picked (dp).
const TAB_SHIFT_DP := 16.0
## stagger(): time between items, and how many get their own delay (the
## rest arrive with the last one).
const STAGGER_STEP := 0.03
const STAGGER_MAX := 8
## count(): how long a number takes to reach its new value.
const COUNT_TIME := 0.4
## burst(): dots in one burst.
const BURST_DOTS := 12

## Easing curves (motion spec, v0.3): every kind uses one of these.
enum Ease {
	STANDARD,  ## ease-out cubic: fades, small moves
	EMPHASIZED,  ## ease-out quint: things that enter (cards, pages)
	EXIT,  ## ease-in cubic: things that leave
	SPRING,  ## a light spring (about 3% past, then settles): sheets
}

## How a node enters or leaves. Offsets are in dp.
enum Kind {
	FADE,  ## opacity only
	RISE,  ## fade + 12 dp up (start page cards)
	SLIDE_UP,  ## fade + 16 dp up (portal card)
	SHEET,  ## from the bottom edge, by its own height (bottom sheets)
	DROP,  ## fade + from 16 dp above (toasts)
	POP,  ## fade + scale from 96% around the pivot (menus, loading card)
	NUDGE,  ## fade + 8 dp up (chat lines)
	SIDE_LEFT,  ## from the left edge, by its own width (left side sheets)
	SIDE_RIGHT,  ## from the right edge, by its own width (right side sheets)
}

## Effective setting: the user's choice, else the OS's.
var reduce_motion := false:
	set(on):
		if on != reduce_motion:
			reduce_motion = on
			reduce_motion_changed.emit(on)
## Tests and the screen catalog's motion strips: Motion's tweens wait for
## step() instead of running with the clock, so a frame is the same on
## every machine.
var manual := false
var _manual: Array[Tween] = []

var _tweens := {}  # node instance id -> Tween
var _rest := {}  # node instance id -> resting position


func _ready() -> void:
	refresh_reduce_motion()  # the OS's until the app applies Settings > Reduce motion


## Applies Reduce motion: "on", "off", or "" to follow the OS setting.
func refresh_reduce_motion(choice := "") -> void:
	reduce_motion = choice == "on" if choice in ["on", "off"] else Platform.reduce_motion()


## Shows `node` with the `kind` animation over `duration` (default by kind)
## after `delay`. Ends visible, opaque, at scale 1 and its resting position.
func show(node: CanvasItem, kind := Kind.FADE, duration := -1.0, delay := 0.0) -> Tween:
	var id := node.get_instance_id()
	var was_hidden := not node.visible or not _tweens.has(id) and node.modulate.a < 0.01
	var t := _duration(kind, duration)
	if reduce_motion:
		kind = Kind.FADE
		t = REDUCED
	var move := _offset(node, kind)
	return _enter(node, move[0], move[1], t, ease_of(kind), delay, was_hidden)


## Shows `node` sliding in from `shift` px away (page(), tab content).
func show_from(node: CanvasItem, shift: Vector2, duration := STANDARD, ease := Ease.EMPHASIZED,
		delay := 0.0) -> Tween:
	var was_hidden := not node.visible or not _tweens.has(node.get_instance_id()) and node.modulate.a < 0.01
	if reduce_motion:
		return _enter(node, Vector2.ZERO, Vector2.ONE, REDUCED, Ease.STANDARD, 0.0, was_hidden)
	return _enter(node, shift, Vector2.ONE, duration, ease, delay, was_hidden)


## `fade`: how long the fade-in takes (-1: as long as the move; 0: none,
## an opaque page slides in as it is).
func _enter(node: CanvasItem, shift: Vector2, from_scale: Vector2, t: float, ease: Ease, delay: float,
		was_hidden: bool, fade := -1.0) -> Tween:
	var id := node.get_instance_id()
	if node.has_meta(&"motion_lifted"):
		_stop(node)  # it was leaving out of its container: back into it
		was_hidden = true
	var slide := _slide_state(node, was_hidden)
	var p0 := _progress(node, shift, slide) if shift != Vector2.ZERO else 1.0
	var tween := _restart(node)
	node.visible = true
	if was_hidden:
		node.modulate.a = 0.0 if fade != 0.0 else 1.0
		node.scale = from_scale
		p0 = 0.0
		if shift != Vector2.ZERO and (slide.has("base") or slide.has("offsets")):
			_move(node, slide, shift)
	tween.set_parallel(true)
	_ease_tween(tween, Ease.STANDARD if ease == Ease.SPRING else ease)
	if delay > 0.0:
		tween.tween_interval(delay)
		tween.chain()
	tween.tween_property(node, "modulate:a", 1.0, t if fade < 0.0 else maxf(fade, 0.001))
	if shift != Vector2.ZERO:
		tween.tween_method(_slide.bind(node, shift, slide, p0, 1.0, ease), 0.0, 1.0, t) \
			.set_trans(Tween.TRANS_LINEAR)
	if from_scale != Vector2.ONE or node.scale != Vector2.ONE:
		tween.tween_property(node, "scale", Vector2.ONE, t)
	tween.chain().tween_callback(_finish.bind(id))
	return tween


## Hides `node` with the reverse of `kind`. Ends invisible, with modulate,
## scale and position restored so the next show starts clean.
func hide(node: CanvasItem, kind := Kind.FADE, duration := -1.0) -> Tween:
	var id := node.get_instance_id()
	if not node.visible:
		_restart(node).kill()
		_finish(id)
		return null
	var t := _duration(kind, duration) * EXIT_FACTOR
	if reduce_motion:
		kind = Kind.FADE
		t = REDUCED
	var move := _offset(node, kind)
	return _leave(node, move[0], move[1], t)


## Hides `node` sliding `shift` px away (page(), a sheet let go past its
## dismiss point). An item in a container is lifted out of its layout while
## it leaves, so the container lays out what stays at once.
func hide_to(node: CanvasItem, shift: Vector2, duration := STANDARD * EXIT_FACTOR) -> Tween:
	if not node.visible:
		_stop(node)
		_finish(node.get_instance_id())
		return null
	if reduce_motion:
		return _leave(node, Vector2.ZERO, Vector2.ONE, REDUCED)
	return _leave(node, shift, Vector2.ONE, duration)


## `ease`: of the move; `fade`: how long the fade-out takes (-1: as long as
## the move; 0: none).
func _leave(node: CanvasItem, shift: Vector2, to_scale: Vector2, t: float, ease := Ease.EXIT,
		fade := -1.0) -> Tween:
	var id := node.get_instance_id()
	var slide := _slide_state(node, false)
	var p0 := _progress(node, shift, slide) if shift != Vector2.ZERO else 1.0
	var tween := _restart(node)
	tween.set_parallel(true)
	_ease_tween(tween, Ease.EXIT)
	if fade != 0.0:
		tween.tween_property(node, "modulate:a", 0.0, t if fade < 0.0 else fade)
	if shift != Vector2.ZERO:
		tween.tween_method(_slide.bind(node, shift, slide, p0, 0.0, ease), 0.0, 1.0, t) \
			.set_trans(Tween.TRANS_LINEAR)
	if to_scale != Vector2.ONE:
		tween.tween_property(node, "scale", to_scale, t)
	tween.chain().tween_callback(func() -> void:
		if not is_instance_valid(node):
			return
		node.visible = false
		node.modulate.a = 1.0
		node.scale = Vector2.ONE
		_move(node, slide, Vector2.ZERO)
		_unlift(node)
		_finish(id))
	return tween


## Fades `from` out while `to` fades in, in the same place. With a `shift`
## (dp; TabRow content: towards the tab that was picked) `to` arrives from
## that far away and `from` leaves the other way.
func crossfade(from: CanvasItem, to: CanvasItem, duration := FAST, shift := Vector2.ZERO) -> void:
	var px := shift * Ui.ui_scale
	if from and from != to and _was_drawn(from):
		_lift(from)
		if px != Vector2.ZERO:
			hide_to(from, -px, duration)
		else:
			hide(from, Kind.FADE, duration / EXIT_FACTOR)
	if to:
		if px != Vector2.ZERO:
			_enter(to, px, Vector2.ONE, duration, Ease.STANDARD, 0.0, true)
		else:
			show(to, Kind.FADE, duration)


## Page push (`forward`) and pop between two parts of a screen, or one when
## the other is null (a PageStack page over or off the stack). Phones
## (compact) slide by the page's width, the page left behind drifting
## PAGE_PARALLAX the other way; bigger screens cross-fade with a
## PAGE_SHIFT_DP shift. Both stay drawn while they move. `from` ends hidden.
## Returns the leaving tween (else the entering one).
func page(from: CanvasItem, to: CanvasItem, forward := true) -> Tween:
	var any: CanvasItem = to if to else from
	if any == null:
		return null
	# A part shown for the first time has no width yet: take the other's.
	var width := 0.0
	for part: CanvasItem in [to, from]:
		if part is Control:
			width = maxf(width, (part as Control).size.x)
	var leave: Tween
	var enter: Tween
	if reduce_motion:
		if from and from != to and _was_drawn(from):
			_lift(from)
			leave = hide(from, Kind.FADE)
		if to:
			enter = _enter(to, Vector2.ZERO, Vector2.ONE, REDUCED, Ease.STANDARD, 0.0, true)
		return leave if leave else enter
	var compact := any.is_inside_tree() and Ui.is_compact(any.get_viewport()) and width > 0.0
	# Forward: the new page comes from A to the right, the old one goes B to
	# the left; backward mirrors it.
	var far := Vector2(width if compact else Ui.dp(PAGE_SHIFT_DP), 0.0)
	var near := Vector2(width * PAGE_PARALLAX, 0.0) if compact else far
	# Pages without a background of their own (a drill-down's list and
	# section) would show through each other: the one left behind fades
	# out quickly. A PageStack page is opaque and slides alone, unfaded.
	var alone := compact and (from == null or to == null)
	if from and from != to and _was_drawn(from):
		_lift(from)
		var out_fade := 0.0 if alone else (FAST * 0.5 if forward else FAST)
		leave = _leave(from, -near if forward else far, Vector2.ONE, STANDARD if compact else FAST,
			Ease.EMPHASIZED, out_fade)
	if to:
		enter = _enter(to, far if forward else -near, Vector2.ONE, STANDARD, Ease.EMPHASIZED, 0.0, true,
			0.0 if alone else -1.0)
	return leave if leave else enter


## Button and card press: dips to 97% and springs back; `pulse` (round
## thumb buttons) swells a little first instead.
func press(node: Control, pulse := false) -> void:
	if reduce_motion:
		return
	node.pivot_offset = node.size * 0.5
	var tween := _restart(node)
	var low := Vector2(1.06, 1.06) if pulse else Vector2(0.97, 0.97)
	tween.tween_property(node, "scale", low, FAST * 0.4).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_method(_spring_scale.bind(node, low), 0.0, 1.0, FAST * 1.6)
	tween.tween_callback(_finish.bind(node.get_instance_id()))


func _spring_scale(t: float, node: Control, low: Vector2) -> void:
	if is_instance_valid(node):
		node.scale = low.lerp(Vector2.ONE, curve(Ease.SPRING, t))


## Lets `items` arrive one after another, STAGGER_STEP apart, with `kind`
## (Recent cards, history rows, menu items). Only the first STAGGER_MAX get
## their own delay; the rest come with the last. Hidden items stay hidden.
## Reduce motion: one fade.
func stagger(items: Array, kind := Kind.RISE, step := STAGGER_STEP) -> void:
	var i := 0
	for item: CanvasItem in items:
		if not is_instance_valid(item) or not item.visible:
			continue
		# Transparent, not hidden: the container keeps its layout while the
		# items arrive.
		_stop(item)
		item.modulate.a = 0.0
		if reduce_motion:
			show(item, Kind.FADE)
		else:
			show(item, kind, -1.0, mini(i, STAGGER_MAX - 1) * step)
		i += 1


## Counts `label`'s number from `from` to `to` over COUNT_TIME (coins,
## scores, pane progress). `format` turns a whole number into text
## (default: the number). Reduce motion: the new value at once.
func count(label: Control, from: float, to: float, format := Callable()) -> Tween:
	var show_value := func(v: float) -> void:
		if is_instance_valid(label):
			var n := roundi(v)
			label.set(&"text", format.call(n) if format.is_valid() else str(n))
	_stop(label)
	if reduce_motion or is_equal_approx(from, to):
		show_value.call(to)
		return null
	var tween := _restart(label)
	tween.tween_method(show_value, from, to, COUNT_TIME).set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
	tween.tween_callback(_finish.bind(label.get_instance_id()))
	return tween


## A short burst of BURST_DOTS coloured dots at `at` (canvas position) in
## the top overlay layer: a quiz answer right, a sale, a level-up. One
## GPUParticles2D that frees itself. Off with Reduce motion (returns null).
func burst(at: Vector2, colors: Array[Color] = []) -> GPUParticles2D:
	if reduce_motion:
		return null
	var host := UiStack.host(UiStack.Layer.SNACKBAR)
	if host == null:
		return null
	var p := Burst.make(colors if not colors.is_empty() else Burst.default_colors(), BURST_DOTS)
	host.add_child(p)
	p.global_position = at
	p.emitting = true
	p.finished.connect(p.queue_free)
	return p


## Flies a picture from `from_rect` (canvas rect, where it was tapped) to
## `to_node`'s rect: a start page card's picture growing into the loading
## card. A throwaway TextureRect moves (by position and scale), never the
## nodes themselves; it fades as it lands. Off with Reduce motion.
func hero(from_rect: Rect2, to_node: Control, texture: Texture2D, tint := Color(0, 0, 0, 0)) -> Control:
	if reduce_motion or not is_instance_valid(to_node) or not to_node.is_inside_tree() or from_rect.size.x < 1.0:
		return null
	var host := UiStack.host(UiStack.Layer.SNACKBAR)
	if host == null:
		return null
	var to_rect := to_node.get_global_rect()
	if to_rect.size.x < 1.0:
		return null
	var fly := Thumbnail.make(tint)
	fly.name = "Hero"
	fly.texture = texture
	fly.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fly.top_only = (to_node as Thumbnail).top_only if to_node is Thumbnail else false
	fly.size = to_rect.size
	host.add_child(fly)
	var from_scale := from_rect.size / to_rect.size
	fly.position = from_rect.position
	fly.scale = from_scale
	var tween := _track(fly.create_tween()).set_parallel(true)
	_ease_tween(tween, Ease.EMPHASIZED)
	tween.tween_property(fly, "position", to_rect.position, SLOW)
	tween.tween_property(fly, "scale", Vector2.ONE, SLOW)
	tween.chain().tween_property(fly, "modulate:a", 0.0, FAST)
	tween.chain().tween_callback(fly.queue_free)
	return fly


## Where a hero flight starts: the picture that was tapped (start page).
## The next hero_to() within HERO_WAIT seconds flies from it.
const HERO_WAIT := 2.0
var _hero_from := {}


func hero_from(picture: Control) -> void:
	if not is_instance_valid(picture) or not picture.is_inside_tree():
		return
	var tex: Texture2D = picture.get(&"texture") if &"texture" in picture else null
	var tint: Color = picture.get(&"tint") if &"tint" in picture else Color(0, 0, 0, 0)
	_hero_from = {rect = picture.get_global_rect(), texture = tex, tint = tint, at = Time.get_ticks_msec()}


## Lands a pending hero flight on `picture` (the loading card's). False
## when none waits.
func hero_to(picture: Control) -> bool:
	if _hero_from.is_empty():
		return false
	var h := _hero_from
	_hero_from = {}
	if Time.get_ticks_msec() - int(h.at) > HERO_WAIT * 1000.0:
		return false
	return hero(h.rect, picture, h.texture, h.tint) != null


## Finger drag (sheets, snackbars): puts `node` `shift` px from its resting
## place at once, stopping any animation. Release with settle() (back to
## rest) or hide_to() (it continues from where the finger left it).
func drag(node: CanvasItem, shift: Vector2) -> void:
	_stop(node)
	var st := _slide_state(node, false)
	_move(node, st, shift)


## Springs a dragged `node` back to its resting place.
func settle(node: CanvasItem, shift: Vector2) -> Tween:
	var st := _slide_state(node, false)
	var p0 := _progress(node, shift, st)
	var tween := _restart(node)
	var t := STANDARD if not reduce_motion else REDUCED
	tween.set_parallel(true)
	tween.tween_method(_slide.bind(node, shift, st, p0, 1.0, Ease.SPRING), 0.0, 1.0, t)
	if node.modulate.a < 1.0:
		tween.tween_property(node, "modulate:a", 1.0, t)
	tween.chain().tween_callback(_finish.bind(node.get_instance_id()))
	return tween


## The eased value of `t` (0..1) along `ease`.
static func curve(ease: Ease, t: float) -> float:
	t = clampf(t, 0.0, 1.0)
	match ease:
		Ease.EMPHASIZED:
			return 1.0 - pow(1.0 - t, 5.0)
		Ease.EXIT:
			return t * t * t
		Ease.SPRING:
			return _spring(t) + t * (1.0 - _spring(1.0))  # ends exactly at 1
	return 1.0 - pow(1.0 - t, 3.0)


## Step response of a spring with damping 0.75, settled by t = 1.
static func _spring(t: float) -> float:
	const Z := 0.75
	const W := 8.0
	var wd := W * sqrt(1.0 - Z * Z)
	return 1.0 - exp(-Z * W * t) * (cos(wd * t) + Z * W / wd * sin(wd * t))


## The ease each kind enters with.
static func ease_of(kind: Kind) -> Ease:
	match kind:
		Kind.SHEET, Kind.SIDE_LEFT, Kind.SIDE_RIGHT:
			return Ease.SPRING
		Kind.FADE:
			return Ease.STANDARD
	return Ease.EMPHASIZED


func _ease_tween(tween: Tween, ease: Ease) -> void:
	match ease:
		Ease.EMPHASIZED:
			tween.set_trans(Tween.TRANS_QUINT).set_ease(Tween.EASE_OUT)
		Ease.EXIT:
			tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		_:
			tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


## `node` was placed again while it may be sliding (a sheet fitted to
## content that grew): a running slide goes on to the new resting offsets
## instead of putting the old ones back.
func moved_rest(node: Control) -> void:
	var st: Dictionary = _rest.get(node.get_instance_id(), {})
	if st.has("offsets"):
		st.offsets = Vector4(node.offset_left, node.offset_top, node.offset_right, node.offset_bottom)


## Manual mode only: moves every Motion tween on by `seconds`.
func step(seconds: float) -> void:
	for tween in _manual.duplicate():
		if tween.is_valid():
			tween.custom_step(seconds)
	_manual = _manual.filter(func(t: Tween) -> bool: return t.is_valid())


## True while `node` has a Motion animation running.
func is_animating(node: CanvasItem) -> bool:
	var tween: Tween = _tweens.get(node.get_instance_id())
	return tween != null and tween.is_valid() and (tween.is_running() or manual)


## Snaps every running animation of `node` to its end state.
func finish_now(node: CanvasItem) -> void:
	var tween: Tween = _tweens.get(node.get_instance_id())
	if tween and tween.is_valid():
		tween.custom_step(10.0)


## Stops `node`'s running animation where it is (no new tween).
func _stop(node: CanvasItem) -> void:
	var old: Tween = _tweens.get(node.get_instance_id())
	if old and old.is_valid():
		old.kill()
	_unlift(node)


## True when `node` is showing, or was just hidden by its screen's layout
## this frame (a drill-down hides the list before asking for the motion):
## it has been laid out and is not on its way out already.
func _was_drawn(node: CanvasItem) -> bool:
	if node.visible:
		return true
	return node is Control and (node as Control).size.x > 0.0 and node.is_inside_tree() \
		and node.get_parent() is CanvasItem and (node.get_parent() as CanvasItem).is_visible_in_tree()


## Takes a container's child out of its layout while it leaves, so it can
## keep its place (and be drawn) while the container lays out the rest.
func _lift(node: CanvasItem) -> void:
	var c := node as Control
	if c == null or not (c.get_parent() is Container) or c.top_level:
		return
	var old: Tween = _tweens.get(c.get_instance_id())
	if old and old.is_valid():
		old.kill()
	_rest.erase(c.get_instance_id())  # its resting place is in other coordinates now
	var rect := c.get_global_rect()
	c.visible = true
	c.top_level = true
	c.set_meta(&"motion_lifted", true)
	# On its way out: no taps, no focus.
	c.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	c.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	c.global_position = rect.position
	c.size = rect.size


func _unlift(node: CanvasItem) -> void:
	if is_instance_valid(node) and node.has_meta(&"motion_lifted"):
		node.remove_meta(&"motion_lifted")
		node.top_level = false
		var c := node as Control
		c.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_INHERITED
		c.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED
		_rest.erase(node.get_instance_id())


func _duration(kind: Kind, duration: float) -> float:
	if duration >= 0.0:
		return duration
	match kind:
		Kind.POP, Kind.NUDGE:
			return FAST
		_:
			return STANDARD


func _restart(node: CanvasItem) -> Tween:
	var id := node.get_instance_id()
	var old: Tween = _tweens.get(id)
	if old and old.is_valid():
		old.kill()
	var tween := _track(node.create_tween())
	_tweens[id] = tween
	return tween


func _track(tween: Tween) -> Tween:
	if manual:
		tween.pause()
		_manual.append(tween)
	return tween


## Slide state shared by a node's show and hide: "base" is its resting
## position. A container child that was hidden has no trustworthy position
## until its container sorts, so its base is read on the first step.
func _slide_state(node: CanvasItem, was_hidden: bool) -> Dictionary:
	var id := node.get_instance_id()
	if _rest.has(id):
		return _rest[id]  # an animation is running: keep its resting place
	var st := {}
	if not (was_hidden and node.get_parent() is Container) and (node is Control or node is Node2D):
		st.base = node.position
	if _moves_by_offsets(node):
		var c := node as Control
		st.offsets = Vector4(c.offset_left, c.offset_top, c.offset_right, c.offset_bottom)
	_rest[id] = st
	return st


## A Control its container doesn't place slides by shifting its four
## offsets. Writing `position` would bake its size at that moment into the
## offsets: a size grown for a frame by a passing tall minimum (a wrapping
## label measured before it had a width) then stayed, and the history sheet
## ended taller than the screen with Clear all history cut off.
static func _moves_by_offsets(node: CanvasItem) -> bool:
	return node is Control and not (node.get_parent() is Container)


## A slide step: `t` runs 0..1 linearly; the node goes from progress `p0`
## to `p1` (1 = at rest) along `ease`.
func _slide(t: float, node: CanvasItem, offset: Vector2, st: Dictionary, p0: float, p1: float,
		ease: Ease) -> void:
	if not is_instance_valid(node):
		return
	var p := lerpf(p0, p1, curve(ease, t))
	_move(node, st, offset * (1.0 - p))


## Puts `node` `shift` away from its resting place.
func _move(node: CanvasItem, st: Dictionary, shift: Vector2) -> void:
	if st.has("offsets"):
		var o: Vector4 = st.offsets
		var c := node as Control
		c.offset_left = o.x + shift.x
		c.offset_top = o.y + shift.y
		c.offset_right = o.z + shift.x
		c.offset_bottom = o.w + shift.y
		return
	if not st.has("base"):
		if shift == Vector2.ZERO:
			return  # never moved: nothing to put back
		st.base = node.position
	node.position = st.base + shift


## How far along a slide the node is now (1 = at rest), so an interrupted
## animation continues from where it is.
func _progress(node: CanvasItem, offset: Vector2, st: Dictionary) -> float:
	if not st.has("base") or not node.visible:
		return 0.0
	var base: Vector2 = st.base
	var along: float = (node.position - base).dot(offset) / offset.length_squared()
	return clampf(1.0 - along, 0.0, 1.0)


## [position offset, scale] at the hidden end of `kind`.
func _offset(node: CanvasItem, kind: Kind) -> Array:
	if not (node is Control or node is Node2D):
		return [Vector2.ZERO, Vector2.ONE]
	var d := Ui.ui_scale
	match kind:
		Kind.RISE:
			return [Vector2(0, 12 * d), Vector2.ONE]
		Kind.SLIDE_UP:
			return [Vector2(0, 16 * d), Vector2.ONE]
		Kind.NUDGE:
			return [Vector2(0, 8 * d), Vector2.ONE]
		Kind.DROP:
			return [Vector2(0, -16 * d), Vector2.ONE]
		Kind.SHEET:
			var h: float = node.size.y if node is Control and node.size.y > 0.0 else 64.0 * d
			return [Vector2(0, h), Vector2.ONE]
		Kind.SIDE_LEFT, Kind.SIDE_RIGHT:
			var w: float = node.size.x if node is Control and node.size.x > 0.0 else 64.0 * d
			return [Vector2(-w if kind == Kind.SIDE_LEFT else w, 0), Vector2.ONE]
		Kind.POP:
			if node is Control:
				node.pivot_offset = node.size * 0.5
			return [Vector2.ZERO, Vector2(0.96, 0.96)]
	return [Vector2.ZERO, Vector2.ONE]


func _finish(id: int) -> void:
	_tweens.erase(id)
	_rest.erase(id)
