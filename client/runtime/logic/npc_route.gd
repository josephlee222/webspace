class_name NpcRoute
extends RefCounted
## Where an NPC is on its route at a moment (v0.3 M17.8). The room sends a
## walk once, as LogicNpc {position, route, speed, route_start_ms}, and
## every app plays it on the room clock with this, so all visitors see the
## NPC in the same place. It is the same walk as the server's walkAt
## (server/internal/logic/npc.go): straight lines from `position` through
## each route point at `speed`, facing the way it walks.
##
## Yaw is in degrees, 0 looking towards -Z (rotation.y in Godot).


## {position: Vector3, yaw: float, walking: bool} after `t` seconds of the
## walk from `from` (where it stood, facing `yaw`) along `route`.
static func at(from: Vector3, yaw: float, route: PackedVector3Array, speed: float, t: float) -> Dictionary:
	if route.is_empty():
		return {position = from, yaw = yaw, walking = false}
	var left := maxf(t, 0.0) * maxf(speed, 0.01)
	var a := from
	for b in route:
		var d := a.distance_to(b)
		if d > 1e-6:
			yaw = heading(a, b)
		if left < d:
			return {position = a.lerp(b, left / d), yaw = yaw, walking = true}
		left -= d
		a = b
	return {position = a, yaw = yaw, walking = false}


## Seconds the whole walk takes.
static func duration(from: Vector3, route: PackedVector3Array, speed: float) -> float:
	var total := 0.0
	var a := from
	for b in route:
		total += a.distance_to(b)
		a = b
	return total / maxf(speed, 0.01)


## The yaw (degrees, 0 towards -Z) looking from a to b on the ground.
static func heading(a: Vector3, b: Vector3) -> float:
	var dx := b.x - a.x
	var dz := b.z - a.z
	if dx * dx + dz * dz < 1e-12:
		return 0.0
	return rad_to_deg(atan2(-dx, -dz))
