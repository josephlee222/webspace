class_name ImageKind
extends RefCounted
## Tells image formats apart by their first bytes, so a file is decoded by
## what it is rather than by its name or a server's content type.
##
##     match ImageKind.of(bytes):
##         ImageKind.PNG: img.load_png_from_buffer(bytes)

enum { UNKNOWN, PNG, JPEG, WEBP, KTX, KTX2 }

const _PNG := [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
const _JPEG := [0xFF, 0xD8, 0xFF]
const _KTX := [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x31, 0x31, 0xBB]  # «KTX 11»
const _KTX2 := [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB]  # «KTX 20»


static func of(data: PackedByteArray) -> int:
	if _starts_with(data, _PNG):
		return PNG
	if _starts_with(data, _JPEG):
		return JPEG
	if _starts_with(data, _KTX):
		return KTX
	if _starts_with(data, _KTX2):
		return KTX2
	# RIFF....WEBP
	if data.size() >= 12 and data.slice(0, 4).get_string_from_ascii() == "RIFF" \
			and data.slice(8, 12).get_string_from_ascii() == "WEBP":
		return WEBP
	return UNKNOWN


## Reads the image file at `path` and decodes it by its first bytes (PNG,
## JPEG, WebP, KTX or KTX2), whatever its name: files in the asset cache
## have no extension, which Image.load_from_file needs. Null if it can't.
## Any thread.
static func load_file(path: String) -> Image:
	var data := FileAccess.get_file_as_bytes(path)
	if data.is_empty():
		return null
	var img := Image.new()
	var err := decode(data, img)
	if of(data) in [KTX, KTX2]:
		err = img.load_ktx_from_buffer(data)
	return img if err == OK and not img.is_empty() else null


## Decodes PNG, JPEG or WebP into `img` (any thread). KTX files and other
## kinds are left to the caller: returns ERR_FILE_UNRECOGNIZED.
static func decode(data: PackedByteArray, img: Image) -> Error:
	match of(data):
		PNG:
			return img.load_png_from_buffer(data)
		JPEG:
			return img.load_jpg_from_buffer(data)
		WEBP:
			return img.load_webp_from_buffer(data)
	return ERR_FILE_UNRECOGNIZED


## Which way up a JPEG was taken: its EXIF orientation, 1 (upright) to 8, which
## Godot's decoder leaves to its caller. 1 for anything else. Any thread.
static func orientation(data: PackedByteArray) -> int:
	if of(data) != JPEG:
		return 1
	var at := 2
	while at + 4 <= data.size() and data[at] == 0xFF:
		var marker := data[at + 1]
		if marker == 0xDA:  # the picture itself: no more headers
			break
		var length := data[at + 2] << 8 | data[at + 3]
		if marker == 0xE1 and data.slice(at + 4, at + 8).get_string_from_ascii() == "Exif":
			return _exif_orientation(data.slice(at + 10, at + 2 + length))
		at += 2 + length
	return 1


## The orientation tag of a TIFF header's first list of tags.
static func _exif_orientation(tiff: PackedByteArray) -> int:
	if tiff.size() < 14:
		return 1
	var stream := StreamPeerBuffer.new()
	stream.data_array = tiff
	stream.big_endian = tiff[0] == 0x4D  # "MM"
	stream.seek(4)
	var list := stream.get_u32()
	if list + 2 > tiff.size():
		return 1
	stream.seek(list)
	for i in stream.get_u16():
		var entry := list + 2 + i * 12
		if entry + 12 > tiff.size():
			break
		stream.seek(entry)
		if stream.get_u16() == 0x0112:
			stream.seek(entry + 8)
			var way := stream.get_u16()
			return way if way >= 1 and way <= 8 else 1
	return 1


static func _starts_with(data: PackedByteArray, magic: Array) -> bool:
	if data.size() < magic.size():
		return false
	for i in magic.size():
		if data[i] != magic[i]:
			return false
	return true
