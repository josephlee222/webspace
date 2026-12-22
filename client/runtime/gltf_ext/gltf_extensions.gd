class_name GltfExtensions
extends RefCounted
## Registers the client's glTF import extensions with Godot, once.
##
## Godot keeps a single global list of GLTFDocumentExtensions, so this runs
## on the main thread before the first load (SpaceLoader calls it). Add new
## extensions to EXTENSIONS; each is a GLTFDocumentExtension script in this
## folder.

const EXTENSIONS: Array[Script] = [
	preload("res://runtime/gltf_ext/ws_collide_extension.gd"),
	preload("res://runtime/gltf_ext/omi_spawn_point_extension.gd"),
	preload("res://runtime/gltf_ext/omi_link_extension.gd"),
	preload("res://runtime/gltf_ext/ws_visibility_extension.gd"),
	preload("res://runtime/gltf_ext/image_mipmaps_extension.gd"),
	preload("res://runtime/gltf_ext/ws_material_extension.gd"),
	preload("res://runtime/gltf_ext/vertex_colours_extension.gd"),  # after it: only what stays Godot's material
	preload("res://runtime/gltf_ext/ws_pane_extension.gd"),
	preload("res://runtime/gltf_ext/ws_traffic_extension.gd"),
	preload("res://runtime/gltf_ext/omi_seat_extension.gd"),
]

static var _registered := false


static func ensure_registered() -> void:
	if _registered:
		return
	_registered = true
	for script in EXTENSIONS:
		GLTFDocument.register_gltf_document_extension(script.new())
