class_name SpaceSeats
extends Node
## The open space's seats (docs/voxel-spaces.md "Seats"): nodes with OMI_seat
## in the scene and its streamed chunks. A seat in reach shows "Sit" on the
## interact prompt (InteractModel.seats); pressing it sits the avatar down
## (AvatarController.sit) with the sit gesture, which others see as usual.
## Moving or jumping stands it up in front of the seat. Sitting is the
## visitor's own: no room, no logic.json.
##
## The avatar's sit clip (client/avatar/models/generate.py clip_sit) puts
## the hips SIT_DROP_M under where they stand, at about a bench's height,
## so a seat's `back` point sets where the hips go and `knee` the way the
## avatar faces; feet are not placed (no leg IK yet).

## Seats this near (metres, to the seat's back point) can be sat on.
const REACH_M := 1.6
## From the seat's back point to the avatar's origin: forward, and down
## (the sit clip's hips over its feet).
const BACK_TO_ORIGIN_M := 0.17
const SIT_DROP_M := 0.45
## Standing up puts the avatar this far in front of the feet point.
const STAND_AHEAD_M := 0.3
## Seats looked through for a prompt.
const MAX_SEATS := 512

var _seats: Array[Node3D] = []


## Collects the seats under `root` (the space's scene or a chunk).
func add(root: Node) -> void:
	# Untyped: a freed node (a chunk that went) fits no type.
	_seats = _seats.filter(func(n: Variant) -> bool: return is_instance_valid(n))
	for n: Node in root.find_children("*", "Node3D", true, false) + [root]:
		if n.has_meta(OmiSeatExtension.META) and _seats.size() < MAX_SEATS:
			_seats.append(n as Node3D)


func clear() -> void:
	_seats.clear()


func count() -> int:
	return _seats.size()


## Seats in reach of `at`, nearest first: [{name, at, prompt}] where name
## is the seat's id for pose_of().
func in_reach(at: Vector3) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for i in _seats.size():
		if not is_instance_valid(_seats[i]):
			continue
		var n := _seats[i]
		if not n.is_inside_tree() or not n.is_visible_in_tree():
			continue
		var back := n.global_transform * (n.get_meta(OmiSeatExtension.META).back as Vector3)
		var d := back.distance_to(at)
		if d <= REACH_M:
			found.append({name = str(i), at = back, prompt = tr("Sit"), d = d})
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.d < b.d)
	return found


## Where the avatar goes to sit on seat `id` (from in_reach): {sit:
## Transform3D (origin and facing), stand: Vector3}, or {} when it is gone.
func pose_of(id: String) -> Dictionary:
	var i := int(id) if id.is_valid_int() else -1
	if i < 0 or i >= _seats.size() or not is_instance_valid(_seats[i]):
		return {}
	return pose(_seats[i].global_transform, _seats[i].get_meta(OmiSeatExtension.META))


## The avatar's sitting transform and standing point for a seat
## (OmiSeatExtension.parse) on a node at `xf`.
static func pose(xf: Transform3D, seat: Dictionary) -> Dictionary:
	var back: Vector3 = xf * (seat.back as Vector3)
	var knee: Vector3 = xf * (seat.knee as Vector3)
	var foot: Vector3 = xf * (seat.foot as Vector3)
	var forward := Vector3(knee.x - back.x, 0.0, knee.z - back.z)
	if forward.length_squared() < 1e-6:
		forward = -xf.basis.z
		forward.y = 0.0
	forward = forward.normalized()
	var origin := Vector3(back.x, back.y - SIT_DROP_M, back.z) + forward * BACK_TO_ORIGIN_M
	var basis := Basis.looking_at(forward, Vector3.UP)
	var stand := Vector3(foot.x, foot.y, foot.z) + forward * STAND_AHEAD_M
	stand.y = maxf(foot.y, origin.y) + 0.05
	return {sit = Transform3D(basis, origin), stand = stand}
