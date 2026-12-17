class_name AvatarBones
extends RefCounted
## Finds the humanoid bones of an imported avatar's skeleton (v0.2 M9.4).
##
## Bones are named by VRM 1.0 humanoid names (hips, leftUpperArm...). A VRM
## file says which node is which bone; for any other rig the names are
## matched against the rigs people export (Mixamo, Rigify, VRoid, Unreal,
## Godot's SkeletonProfileHumanoid and our own built-in rig). After import
## the mapped bones are renamed to SkeletonProfileHumanoid names
## (profile_name), so every avatar ends up with the same bone names.

## The bones an avatar needs to be animated (VRM 1.0's required set).
const REQUIRED: Array[StringName] = [
	&"hips", &"spine", &"head",
	&"leftUpperArm", &"leftLowerArm", &"leftHand", &"rightUpperArm", &"rightLowerArm", &"rightHand",
	&"leftUpperLeg", &"leftLowerLeg", &"leftFoot", &"rightUpperLeg", &"rightLowerLeg", &"rightFoot",
]
## Every bone the importer places, in parent-first order.
const ALL: Array[StringName] = [
	&"hips", &"spine", &"chest", &"upperChest", &"neck", &"head",
	&"leftShoulder", &"leftUpperArm", &"leftLowerArm", &"leftHand",
	&"rightShoulder", &"rightUpperArm", &"rightLowerArm", &"rightHand",
	&"leftUpperLeg", &"leftLowerLeg", &"leftFoot", &"leftToes",
	&"rightUpperLeg", &"rightLowerLeg", &"rightFoot", &"rightToes",
]
## Our built-in rig (client/avatar/models/generate.py) in humanoid names.
const BUILTIN := {
	&"hips": "hips", &"spine": "spine", &"chest": "chest", &"neck": "neck", &"head": "head",
	&"leftUpperArm": "upper_arm.L", &"leftLowerArm": "lower_arm.L", &"leftHand": "hand.L",
	&"rightUpperArm": "upper_arm.R", &"rightLowerArm": "lower_arm.R", &"rightHand": "hand.R",
	&"leftUpperLeg": "upper_leg.L", &"leftLowerLeg": "lower_leg.L", &"leftFoot": "foot.L",
	&"rightUpperLeg": "upper_leg.R", &"rightLowerLeg": "lower_leg.R", &"rightFoot": "foot.R",
}

## Known names, lower case, with prefixes like "mixamorig:" already cut off.
## {s}: l or r; {side}: left or right; {S}: L or R as the rig spells it.
const PATTERNS := {
	&"hips": ["hips", "hip", "pelvis", "j_bip_c_hips", "def-spine", "def-hips"],
	&"spine": ["spine", "spine_01", "j_bip_c_spine", "def-spine.001"],
	&"chest": ["chest", "spine1", "spine_02", "j_bip_c_chest", "def-spine.002"],
	&"upperChest": ["upperchest", "upper_chest", "spine2", "spine_03", "j_bip_c_upperchest", "def-spine.003"],
	&"neck": ["neck", "neck_01", "j_bip_c_neck", "def-spine.004", "def-neck"],
	&"head": ["head", "j_bip_c_head", "def-spine.006", "def-head"],
	&"Shoulder": ["{side}shoulder", "shoulder.{s}", "shoulder_{s}", "clavicle_{s}", "j_bip_{s}_shoulder",
		"def-shoulder.{s}"],
	&"UpperArm": ["{side}upperarm", "{side}arm", "upper_arm.{s}", "upperarm_{s}", "j_bip_{s}_upperarm",
		"def-upper_arm.{s}"],
	&"LowerArm": ["{side}lowerarm", "{side}forearm", "lower_arm.{s}", "lowerarm_{s}", "forearm.{s}",
		"j_bip_{s}_lowerarm", "def-forearm.{s}"],
	&"Hand": ["{side}hand", "hand.{s}", "hand_{s}", "j_bip_{s}_hand", "def-hand.{s}"],
	&"UpperLeg": ["{side}upperleg", "{side}upleg", "upper_leg.{s}", "thigh_{s}", "thigh.{s}", "j_bip_{s}_upperleg",
		"def-thigh.{s}"],
	&"LowerLeg": ["{side}lowerleg", "{side}leg", "lower_leg.{s}", "calf_{s}", "shin.{s}", "j_bip_{s}_lowerleg",
		"def-shin.{s}"],
	&"Foot": ["{side}foot", "foot.{s}", "foot_{s}", "j_bip_{s}_foot", "def-foot.{s}"],
	&"Toes": ["{side}toes", "{side}toebase", "toes.{s}", "toe.{s}", "ball_{s}", "j_bip_{s}_toebase", "def-toe.{s}"],
}

static var _lookup := {}


## The SkeletonProfileHumanoid name of a humanoid bone (leftUpperArm ->
## LeftUpperArm).
static func profile_name(humanoid: StringName) -> String:
	var s := String(humanoid)
	return s.left(1).to_upper() + s.substr(1)


## Cuts the prefixes exporters add: "mixamorig:", "mixamorig1_",
## "Armature|", "Character_" and similar, and lower-cases the rest.
static func normalise(bone_name: String) -> String:
	var n := bone_name.strip_edges()
	for sep in [":", "|"]:
		if n.contains(sep):
			n = n.get_slice(sep, n.get_slice_count(sep) - 1)
	n = n.to_lower()
	var mixamo := RegEx.create_from_string("^mixamorig\\d*_")
	n = mixamo.sub(n, "")
	return n


## The humanoid bone a bone name stands for, or &"" when none.
static func guess_name(bone_name: String) -> StringName:
	if _lookup.is_empty():
		_build_lookup()
	return _lookup.get(normalise(bone_name), &"")


## Humanoid name -> bone index, guessed from the skeleton's bone names. The
## first bone wins when two match (parents come first).
static func guess(skel: Skeleton3D) -> Dictionary:
	var out := {}
	for i in skel.get_bone_count():
		var h := guess_name(skel.get_bone_name(i))
		if h != &"" and not out.has(h):
			out[h] = i
	return out


## Humanoid name -> bone index from a VRM humanoid map (humanoid name ->
## glTF node index), through the bones the importer made for those nodes.
static func from_nodes(humanoid: Dictionary, state: GLTFState, skel: Skeleton3D) -> Dictionary:
	var out := {}
	for h: String in humanoid:
		var bone := bone_of_node(state, skel, int(humanoid[h]))
		if bone >= 0 and StringName(h) in ALL:
			out[StringName(h)] = bone
	return out


## The bone Godot's importer made for glTF node `node` (it names each bone
## after its node, made unique), or -1.
static func bone_of_node(state: GLTFState, skel: Skeleton3D, node: int) -> int:
	var nodes := state.get_nodes()
	if node < 0 or node >= nodes.size():
		return -1
	return skel.find_bone(nodes[node].resource_name)


## The required bones `map` lacks.
static func missing(map: Dictionary) -> Array[StringName]:
	var out: Array[StringName] = []
	for h in REQUIRED:
		if not map.has(h):
			out.append(h)
	return out


static func _build_lookup() -> void:
	for key: StringName in PATTERNS:
		for pattern: String in PATTERNS[key]:
			if not pattern.contains("{"):
				_lookup[pattern] = key
				continue
			for side in [["left", "l"], ["right", "r"]]:
				var h := StringName(side[0] + String(key))
				_lookup[pattern.replace("{side}", side[0]).replace("{s}", side[1])] = h
	for h in ALL:  # Godot's profile names and VRM's own, as written
		_lookup[String(h).to_lower()] = h
	for h: StringName in BUILTIN:
		_lookup[String(BUILTIN[h]).to_lower()] = h
