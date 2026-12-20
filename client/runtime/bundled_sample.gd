class_name BundledSample
extends RefCounted
## The sample space built into the app, which opens offline from the start
## page. Which sample it is is one project setting, webspace/bundled_sample
## (a folder name under samples/, "plaza" by default): `build.py assets`
## copies that sample to res://spaces/sample/, and exports bundle its packed
## copy there. Its title comes from its own space.json, so swapping the
## sample needs no code change.

const SETTING := "webspace/bundled_sample"
const DEFAULT := "plaza"
## Where build.py puts the bundled copy, whichever sample it is.
const DIR := "res://spaces/sample"


## The sample's folder name under samples/ ("plaza").
static func space_name() -> String:
	var v := String(ProjectSettings.get_setting(SETTING, DEFAULT)).strip_edges()
	return v if v != "" else DEFAULT


## The scene to open: from a checkout (the editor, tests) the repo's own
## samples/<name>/scene.glb, so a regenerated sample shows at once; in an
## exported app the bundled copy. "" when neither exists.
static func scene_path() -> String:
	var repo := ProjectSettings.globalize_path("res://").path_join(
		"../samples/%s/scene.glb" % space_name()).simplify_path()
	if not OS.has_feature("template") and FileAccess.file_exists(repo):
		return repo
	var bundled := DIR.path_join("scene.glb")
	return bundled if FileAccess.file_exists(bundled) else ""


## The sample's title as its space.json gives it ("Plaza"), else its folder
## name. The start page asks once as it builds; the manifest is a few
## hundred bytes.
static func title() -> String:
	var scene := scene_path()
	var manifest: Variant = null
	if scene != "":
		manifest = JSON.parse_string(FileAccess.get_file_as_string(scene.get_base_dir().path_join("space.json")))
	var named := String(manifest.get("title", "")).strip_edges() if manifest is Dictionary else ""
	return named if named != "" else space_name().capitalize()
