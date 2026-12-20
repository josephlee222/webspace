class_name TagStack
extends RefCounted
## Keeps name tags apart on screen (v0.4.0 R.26): once a frame, the tags
## that show are taken nearest first; one that would overlap a nearer one
## is lifted just above it (NameTag eases there). People standing in a
## row at different distances then read as a column of names, not a pile.
## A few dozen tags at most show at once (they hide past 14 m), so the
## plain pairwise check is cheap.

## Space between stacked tags on screen (dp), and the most a tag lifts (m).
const GAP_DP := 4.0
const MAX_LIFT_M := 2.0

static var _tags: Array = []  # NameTags
static var _frame := -1


static func add(tag: NameTag) -> void:
	if not _tags.has(tag):
		_tags.append(tag)


static func remove(tag: NameTag) -> void:
	_tags.erase(tag)


## Lays out every tag for `viewport`'s camera, once per frame (the first
## tag to ask does it).
static func run(viewport: Viewport) -> void:
	var frame := Engine.get_process_frames()
	if frame == _frame or viewport == null:
		return
	_frame = frame
	layout(viewport.get_camera_3d(), viewport.get_visible_rect().size.y)


## Lifts overlapping tags for `camera` on a view `view_h` pixels tall.
static func layout(camera: Camera3D, view_h: float) -> void:
	if camera == null or view_h <= 0.0:
		return
	var shown: Array = []  # [distance, tag, rect at rest, pixels per metre]
	for t: Variant in _tags:  # untyped: a freed tag must not stop the loop
		if not is_instance_valid(t):
			continue
		var tag := t as NameTag
		if not tag.is_visible_in_tree() or tag.alpha <= 0.0:
			tag.lift = 0.0
			continue
		var rest := tag.global_position - Vector3.UP * tag.lift_now
		if camera.is_position_behind(rest):
			continue
		var dist := rest.distance_to(camera.global_position)
		var per_m := WorldText.pixels_per_metre(dist, camera, view_h)
		var box := tag.card_rect()
		var s := tag.scale.x
		var centre := camera.unproject_position(rest + Vector3.UP * (box.get_center().y * s))
		var size := box.size * s * per_m
		shown.append([dist, tag, Rect2(centre - size * 0.5, size), per_m])
	shown.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var placed: Array[Rect2] = []
	var gap := Ui.dp(GAP_DP)
	for e: Array in shown:
		var r: Rect2 = e[2]
		var start_y := r.position.y
		var moved := true
		var tries := placed.size() + 1
		while moved and tries > 0:
			moved = false
			tries -= 1
			for p in placed:
				if r.intersects(p):
					r.position.y = p.position.y - gap - r.size.y
					moved = true
		placed.append(r)
		(e[1] as NameTag).lift = minf((start_y - r.position.y) / float(e[3]), MAX_LIFT_M)
