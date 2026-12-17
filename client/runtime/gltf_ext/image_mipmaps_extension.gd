class_name ImageMipmapsExtension
extends GLTFDocumentExtension
## Gives a space's PNG, JPEG and WebP textures mipmaps (voxel plan VX-1).
##
## SpaceLoader imports embedded images uncompressed, and Godot then makes
## ImageTextures without mipmaps: distant floors shimmer, and a sampler that
## asks for mipmaps (glTF 9986 NEAREST_MIPMAP_LINEAR, the voxel grain) has
## none to use. This extension decodes those images itself, on the loader's
## worker thread, and adds the mipmap chain before Godot uploads them.
## KTX2 (packed spaces) already carries its own mipmaps and is left to
## Godot.

## Images larger than this on either side are left to Godot as they are
## (a mipmap chain on a huge texture costs a third more memory again).
const MAX_SIDE := 8192


func _parse_image_data(_state: GLTFState, image_data: PackedByteArray, _mime_type: String, ret_image: Image) -> Error:
	var img := Image.new()
	if ImageKind.decode(image_data, img) != OK or img.is_empty():
		return OK  # not ours (KTX2) or unreadable: Godot's own path decides
	if maxi(img.get_width(), img.get_height()) > MAX_SIDE:
		return OK
	if img.is_compressed():
		return OK
	if not img.has_mipmaps():
		img.generate_mipmaps()
	ret_image.copy_from(img)
	return OK
