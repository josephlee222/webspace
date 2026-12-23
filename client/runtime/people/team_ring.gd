class_name TeamRing
extends MeshInstance3D
## The ring under someone on a team: the team's shape (TeamMark) in its colour,
## lying on the ground at their feet and turning with them. A dark edge outside
## and a light one inside keep it readable on a floor of the same colour. It
## follows the ground's slope, and stays down (a little smaller) while they
## jump. One mesh per team, shared by everyone on it.
##
## A child of an avatar's body (AvatarController, RemoteAvatar): it reads the
## body's `visual` for the way they face.

## Distance from the middle to the band's outer sides, by mark (metres): about
## as much floor for each.
const INSIDE_M: Array[float] = [0.52, 0.46, 0.36, 0.42]
## Each band's outer and inner edge, as shares of that.
const EDGE := [1.12, 1.0]
const BAND := [1.0, 0.76]
const LIGHT := [0.76, 0.69]
const EDGE_COLOUR := Color(0.05, 0.06, 0.09)
## It hangs this far over the ground, metres.
const OVER_M := 0.03
## Ground further below than this has no ring on it.
const DROP_M := 6.0
## How much smaller it gets per metre in the air, at most SHRINK_MOST.
const SHRINK_PER_M := 0.25
const SHRINK_MOST := 0.5
## Not drawn further away than this.
const FAR_M := 45.0

static var _meshes := {}  # mark and colour -> ArrayMesh
static var _material: StandardMaterial3D

var _ground := NAN  # its height in the world; NAN for none below
var _normal := Vector3.UP
var _cast_at := Vector3.INF


func _init() -> void:
	name = "TeamRing"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	visibility_range_end = FAR_M


## Shows team `team`'s mark (from 1) in `colour`.
func show_team(team: int, colour: Color) -> void:
	mesh = _mesh(team, colour)


## Looks for the ground again once the body has moved.
func _physics_process(_delta: float) -> void:
	var at := (get_parent() as Node3D).global_position
	if not is_visible_in_tree() or at.is_equal_approx(_cast_at):
		return
	_cast_at = at
	var ray := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.5, at + Vector3.DOWN * DROP_M, PhysicsLayers.WORLD)
	if get_parent() is CollisionObject3D:
		ray.exclude = [(get_parent() as CollisionObject3D).get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	_ground = hit.position.y if hit else NAN
	_normal = hit.normal if hit and hit.normal.y > 0.6 else Vector3.UP
	if is_physics_interpolated():
		_settle()


## Remote bodies move every drawn frame, not every physics step.
func _process(_delta: float) -> void:
	if not is_physics_interpolated():
		_settle()


## Lies down on the ground found, turned the way the body faces.
func _settle() -> void:
	var body := get_parent() as Node3D
	var visual := body.get(&"visual") as Node3D
	var facing := -(visual if visual else body).global_basis.z
	facing.y = 0.0
	transform = lying(body.global_position.y, _ground, _normal, facing)


## Where the ring lies in the body's space: `feet` and `ground` are heights in
## the world (`ground` NAN: nothing below, so it stays at the feet).
static func lying(feet: float, ground: float, normal: Vector3, facing: Vector3) -> Transform3D:
	var up := 0.0 if is_nan(ground) else maxf(feet - ground, 0.0)
	var size := 1.0 - minf(up * SHRINK_PER_M, SHRINK_MOST)
	var way := facing.slide(normal)
	var turned := Basis.looking_at(way, normal) if way.length_squared() > 1e-6 else Basis.IDENTITY
	return Transform3D(turned.scaled(Vector3.ONE * size), Vector3.DOWN * (up if is_nan(ground) else feet - ground) + normal * OVER_M)


static func _mesh(team: int, colour: Color) -> ArrayMesh:
	var key := "%s#%s" % [TeamMark.icon(team), colour.to_html(false)]
	if _meshes.has(key):
		return _meshes[key]
	var inside := INSIDE_M[posmod(team - 1, INSIDE_M.size())]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	for band: Array in [[EDGE, EDGE_COLOUR], [BAND, colour], [LIGHT, colour.lerp(Color.WHITE, 0.75)]]:
		st.set_color(band[1])
		var out := TeamMark.outline(team, inside * float(band[0][0]))
		var into := TeamMark.outline(team, inside * float(band[0][1]))
		for i in out.size():
			var j := (i + 1) % out.size()
			for p: Vector2 in [out[i], out[j], into[j], out[i], into[j], into[i]]:
				st.add_vertex(Vector3(p.x, 0.0, p.y))
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_material.vertex_color_use_as_albedo = true
		_material.vertex_color_is_srgb = true
		_material.disable_fog = true
	st.set_material(_material)
	_meshes[key] = st.commit()
	return _meshes[key]
