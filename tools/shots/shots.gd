extends SceneTree
## Renders a sample space from the cameras its generator lists (views.json),
## with the space's own look and the app's loader, extensions and lighting:
## pictures for pull requests (voxel plan). Run through `python tools/build.py
## shots`, which passes:
##   -- <views.json> <space folder> <output folder> <width> <height> [thumbnail.png]
## Writes <space>-<view>.png and <space>-stats.json (triangles and draw calls
## in each view, shadow passes included, after culling and visibility
## ranges). With a thumbnail path, the first view is also saved there at
## 320 x 180 (build.py shots --thumbnails), or at the size given after it as
## "thumb_size=800x450". The work is in shot_runner.gd.


var _runner: RefCounted  # kept while it works


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 5:
		push_error("shots.gd: want <views.json> <space folder> <out folder> <width> <height>")
		quit(2)
		return
	_runner = load(get_script().resource_path.get_base_dir().path_join("shot_runner.gd")).new()
	_runner.start(self, args)
