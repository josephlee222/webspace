class_name ViewThumbnails
extends Node
## Pictures of where you were (v0.2 M7.20, review D7): when the person
## leaves a space that ships no thumbnail of its own, a 320 x 180 picture
## of the view becomes its picture in History, the start page and the
## address suggestions. The view is rendered once into a small viewport
## that shares the world (so the HUD is not in it); cropping, shrinking
## and PNG encoding run on a worker (Places.save_view).
##
## Spaces with a manifest thumbnail keep theirs; local files have no
## address to file a picture under.

## The picture's size in pixels (Places.THUMB_SIZE).
var size := Places.THUMB_SIZE
## Turned off where nothing renders (headless test runs).
var enabled := DisplayServer.get_name() != "headless"

var _viewport: SubViewport
var _camera: Camera3D


## Takes pictures when `runtime` leaves a space.
func attach(runtime: SpaceRuntime) -> void:
	runtime.leaving.connect(_on_leaving)


## Whether leaving `address` should keep a picture of the view.
static func wants(address: String, manifest: Dictionary) -> bool:
	return address != "" and String(manifest.get("thumbnail", "")) == ""


func _on_leaving(address: String, manifest: Dictionary) -> void:
	if not wants(address, manifest):
		return
	var img := snapshot()
	if img:
		Places.save_view(address, img)


## The view from the active camera, without the HUD, or null when nothing
## renders. Draws one small frame at once: the scene is about to go.
func snapshot() -> Image:
	var source := get_viewport().get_camera_3d()
	if not enabled or source == null:
		return null
	if _viewport == null:
		_viewport = SubViewport.new()
		_viewport.name = "ThumbnailView"
		_viewport.size = size
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_camera = Camera3D.new()
		_viewport.add_child(_camera)
		add_child(_viewport)
	_camera.global_transform = source.global_transform
	_camera.fov = source.fov
	_camera.near = source.near
	_camera.far = source.far
	_camera.current = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	RenderingServer.force_draw(false)
	var img := _viewport.get_texture().get_image()
	return img if img and img.get_width() > 1 else null
