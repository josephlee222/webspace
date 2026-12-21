class_name SpaceEffects
extends Node
## The open space's water, lamps, logic, panes, portal looks and seats
## (v0.2 M8-B, M10-C, M11-A, v0.3 M16, 0.4.0 M25.4): owns SpaceWater,
## SpaceLights, SpaceLogic, SpacePanes, SpacePortals and SpaceSeats and
## keeps them in step with the space's scene and streamed chunks, the
## quality tier, the sky's darkness and the room.

var water: SpaceWater
var lights: SpaceLights
var logic: SpaceLogic
var panes: SpacePanes
var portals: SpacePortals
var seats: SpaceSeats


func attach(runtime: SpaceRuntime, avatar: AvatarController, look: SpaceEnvironment, quality: QualityManager,
		presence: PresenceSync) -> void:
	water = SpaceWater.new()
	water.name = "Water"
	water.avatar = avatar
	water.environment = look
	add_child(water)
	lights = SpaceLights.new()
	lights.name = "Lights"
	lights.environment = look
	add_child(lights)
	lights.set_quality(quality.tier)
	quality.tier_changed.connect(lights.set_quality)
	_set_springs(quality.tier)
	quality.tier_changed.connect(_set_springs)
	look.darkness_changed.connect(lights.set_darkness)
	runtime.loaded.connect(_on_loaded)
	if runtime.chunks:
		runtime.chunks.chunk_loaded.connect(_on_chunk)
	seats = SpaceSeats.new()
	seats.name = "Seats"
	add_child(seats)
	runtime.closed.connect(seats.clear)
	runtime.closed.connect(water.clear)
	runtime.closed.connect(lights.clear)
	logic = SpaceLogic.new()
	add_child(logic)
	logic.attach(runtime, presence, lights)
	panes = SpacePanes.new()
	add_child(panes)
	panes.attach(runtime, logic)
	portals = SpacePortals.new()
	portals.name = "Portals"
	add_child(portals)
	portals.attach(runtime, quality)
	logic.portal_changed.connect(portals.set_active)
	if runtime.chunks:
		runtime.chunks.chunk_loaded.connect(func(_id: String, root: Node3D) -> void: portals.add(root))


## Avatar spring bones (hair, cloth) move on Medium and High only.
static func _set_springs(tier: QualityManager.Tier) -> void:
	AvatarSprings.allowed = tier != QualityManager.Tier.LOW


## A scene came in: the space's root or a streamed chunk.
func add(root: Node3D) -> void:
	water.add(root)
	lights.add(root)
	seats.add(root)


func _on_loaded(_url: String, _m: Dictionary, root: Node3D, _at: Transform3D, _info: SpaceInfo) -> void:
	add(root)


func _on_chunk(_id: String, root: Node3D) -> void:
	add(root)
