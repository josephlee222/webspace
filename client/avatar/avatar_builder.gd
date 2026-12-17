class_name AvatarBuilder
extends RefCounted
## Turns a parsed avatar file into an avatar the app can use (v0.2 M9.4).
## Runs on a worker thread (SpaceLoader.process), on nodes outside the tree.
##
## The result is a Node3D "Avatar" holding the file's scene, turned to face
## -Z and scaled to a person's size when the file is far off (centimetres),
## with an AnimationPlayer of the built-in clips baked for its skeleton
## (AvatarRetarget), its humanoid bones renamed to SkeletonProfileHumanoid
## names, spring chains as SpringBoneSimulator3D (AvatarSprings), and
## nothing that does not belong on an avatar: physics bodies, lights,
## cameras, sounds and the file's own animations are removed.

## Head height above the feet outside this range (metres) means the file
## is in other units: it is scaled to TYPICAL_HEAD_M.
const HEAD_RANGE_M := Vector2(0.3, 3.0)
const TYPICAL_HEAD_M := 1.5
## Length given to the last bone of a VRM 0.x spring chain (which only names
## its root), metres.
const SPRING_TIP_M := 0.05
const STRIP := ["CollisionObject3D", "Light3D", "Camera3D", "AudioStreamPlayer3D", "AnimationPlayer",
	"AnimationTree"]


## Outcome: ok, error (""/"no_rig"/"bones"), root (the avatar, or null),
## missing (humanoid names), unplaced (bone names that just follow).
static func build(file_root: Node3D, state: GLTFState, info: Dictionary, motion: AvatarMotion) -> Dictionary:
	var out := {ok = false, error = "", root = null, missing = [], unplaced = PackedStringArray()}
	var skel := _main_skeleton(file_root)
	if skel == null or motion == null:
		out.error = "no_rig"
		return out
	var humanoid: Dictionary = info.get("humanoid", {})
	var map := AvatarBones.from_nodes(humanoid, state, skel) if not humanoid.is_empty() else {}
	var guessed := AvatarBones.guess(skel)
	for h: StringName in guessed:  # fill gaps in a VRM map from the names
		if not map.has(h) and not guessed[h] in map.values():
			map[h] = guessed[h]
	out.missing = AvatarBones.missing(map)
	if not out.missing.is_empty():
		out.error = "bones"
		return out

	_strip(file_root)
	var chains := _spring_chains(skel, state, info.get("springs", []))  # by node name: before renaming
	_rename(file_root, skel, map)
	var avatar := Node3D.new()
	avatar.name = "Avatar"
	avatar.add_child(file_root)
	file_root.transform = _facing_and_size(skel, map, AvatarRetarget.relative_transform(file_root, skel)) \
		* file_root.transform
	var to_model := AvatarRetarget.relative_transform(file_root, skel)
	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer"
	avatar.add_child(player)
	player.add_animation_library(&"", AvatarRetarget.bake(skel, map, to_model, motion, avatar.get_path_to(skel)))
	var chained := _add_springs(avatar, skel, chains)
	var placed := {}
	for h: StringName in map:
		placed[map[h]] = true
	for i in skel.get_bone_count():
		if not placed.has(i) and not chained.has(i):
			out.unplaced.append(skel.get_bone_name(i))
	_own(avatar, avatar)
	out.ok = true
	out.root = avatar
	return out


## The skeleton with the most bones (some files carry small extra ones).
static func _main_skeleton(root: Node) -> Skeleton3D:
	var best: Skeleton3D
	for s: Skeleton3D in root.find_children("*", "Skeleton3D", true, false):
		if best == null or s.get_bone_count() > best.get_bone_count():
			best = s
	return best


static func _strip(root: Node) -> void:
	for type: String in STRIP:
		for n in root.find_children("*", type, true, false):
			if is_instance_valid(n):
				n.get_parent().remove_child(n)
				n.free()


## Humanoid bones get SkeletonProfileHumanoid names; skins that bind them
## by name follow. A name another bone already has is left alone.
static func _rename(root: Node, skel: Skeleton3D, map: Dictionary) -> void:
	var renames := {}
	for h: StringName in map:
		var bone: int = map[h]
		var new_name := AvatarBones.profile_name(h)
		var old := skel.get_bone_name(bone)
		var taken := skel.find_bone(new_name)
		if old == new_name or (taken >= 0 and taken != bone):
			continue
		skel.set_bone_name(bone, new_name)
		renames[old] = new_name
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		var skin := mi.skin
		if skin == null:
			continue
		for i in skin.get_bind_count():
			var bind := String(skin.get_bind_name(i))
			if renames.has(bind):
				skin.set_bind_name(i, renames[bind])


## A transform for the file's root that turns the avatar to face -Z and
## scales it to a person's size when its units are off.
static func _facing_and_size(skel: Skeleton3D, map: Dictionary, to_root: Transform3D) -> Transform3D:
	var rest := AvatarRetarget.global_rests(skel, AvatarRetarget.parent_first(skel))
	var at := func(h: StringName) -> Vector3: return to_root * (rest[map[h]] as Transform3D).origin
	var basis := Basis.IDENTITY
	# Facing -Z, the character's left is -X (as on the built-in rig).
	if (at.call(&"leftUpperArm") as Vector3).x > (at.call(&"rightUpperArm") as Vector3).x:
		basis = Basis(Vector3.UP, PI)
	var feet := minf((at.call(&"leftFoot") as Vector3).y, (at.call(&"rightFoot") as Vector3).y)
	var head := (at.call(&"head") as Vector3).y - feet
	if head < HEAD_RANGE_M.x or head > HEAD_RANGE_M.y:
		basis = basis.scaled(Vector3.ONE * (TYPICAL_HEAD_M / maxf(head, 1e-4)))
	return Transform3D(basis, Vector3.ZERO)


## Spring chains as bone lists: [{bones: Array[int], extend: bool, s: spring}].
static func _spring_chains(skel: Skeleton3D, state: GLTFState, springs: Array) -> Array[Dictionary]:
	var chains: Array[Dictionary] = []
	for s: Dictionary in springs:
		var bones: Array[int] = []
		for node: int in s.joints:
			var bone := AvatarBones.bone_of_node(state, skel, node)
			if bone >= 0:
				bones.append(bone)
		if bones.is_empty():
			continue
		# VRM 0.x names only a chain's root: follow first children to the tip.
		var extend := bones.size() == 1
		while extend:
			var kids := skel.get_bone_children(bones[-1])
			if kids.is_empty():
				break
			bones.append(kids[0])
		chains.append({bones = bones, extend = extend, s = s})
	return chains


## One SpringBoneSimulator3D for all chains; returns the bones in chains.
static func _add_springs(avatar: Node3D, skel: Skeleton3D, chains: Array[Dictionary]) -> Dictionary:
	var chained := {}
	if chains.is_empty():
		return chained
	var sim := SpringBoneSimulator3D.new()
	sim.name = "Springs"
	sim.setting_count = chains.size()
	for i in chains.size():
		var c: Dictionary = chains[i]
		var bones: Array[int] = c.bones
		sim.set_root_bone(i, bones[0])
		sim.set_end_bone(i, bones[-1])
		sim.set_extend_end_bone(i, c.extend)
		if c.extend:
			sim.set_end_bone_length(i, SPRING_TIP_M)
		sim.set_stiffness(i, c.s.stiffness)
		sim.set_gravity(i, c.s.gravity)
		sim.set_gravity_direction(i, c.s.gravity_dir)
		sim.set_drag(i, c.s.drag)
		sim.set_radius(i, c.s.radius)
		for b in bones:
			chained[b] = true
	skel.add_child(sim)
	var watcher := AvatarSprings.new()
	watcher.name = "SpringRange"
	avatar.add_child(watcher)
	return chained


static func _own(node: Node, owner_node: Node) -> void:
	for c in node.get_children():
		c.owner = owner_node
		_own(c, owner_node)
