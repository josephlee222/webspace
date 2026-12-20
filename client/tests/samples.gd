class_name TestSamples
extends RefCounted
## Paths to the sample spaces for tests. Samples live outside the Godot
## project (repo/samples), so they are read from the filesystem.
## tools/build.py test gut generates them before the tests run.


static func plaza_glb() -> String:
	return repo_root().path_join("samples/plaza/scene.glb")


static func gallery_glb() -> String:
	return repo_root().path_join("samples/gallery/scene.glb")


## The quiz hall off the gallery (v0.2 M11-B).
static func quiz_dir() -> String:
	return repo_root().path_join("samples/quiz")


## The farm game off the plaza (v0.3 M18-B); its logic.json and panes are
## committed, its models and Mabel are generated.
static func farm_dir() -> String:
	return repo_root().path_join("samples/farm")


## The Build Yard off the plaza (0.4.0 M21-B); its logic.json and panes are
## committed, Rivet, the signs and the blueprints (with their pictures) are
## generated.
static func yard_dir() -> String:
	return repo_root().path_join("samples/yard")


## The starter template (tools/build.py new-space), built from its voxel source.
static func starter_glb() -> String:
	return repo_root().path_join("samples/starter/scene.glb")


## The neon night corner (v0.4.0 M20-A), built by tools/gltfgen/neon_fixtures.py.
static func neon_corner_glb() -> String:
	return ProjectSettings.globalize_path("res://tests/fixtures/neon/corner/scene.glb")


static func repo_root() -> String:
	return ProjectSettings.globalize_path("res://").path_join("..").simplify_path()


## Node count Godot should create for a .glb: one per glTF node, plus the root.
static func gltf_node_count(glb_path: String) -> int:
	var f := FileAccess.open(glb_path, FileAccess.READ)
	if f == null:
		return -1
	f.seek(12)
	var json_len := f.get_32()
	f.get_32()  # chunk type "JSON"
	var doc: Dictionary = JSON.parse_string(f.get_buffer(json_len).get_string_from_utf8())
	return (doc.get("nodes", []) as Array).size() + 1


## Packed copies of the samples (tools/pack, M5.3). tools/build.py test gut
## writes them to build/packed/<name> before the tests run.
static func packed_glb(space: String) -> String:
	return repo_root().path_join("build/packed").path_join(space).path_join("scene.glb")
