class_name CreatorZip
extends RefCounted
## Turns a space's source, zipped by a server, into a project on this device
## (a remix, or someone else's newer version). The zip comes from outside, so
## only plain files of the kinds a source has are written, inside the
## project's folder, and one that would unpack to more than MAX_BYTES is
## refused before anything is unpacked. Runs on any thread.

## The project starts from this, and its source is then the zip's.
const PLACEHOLDER := "lawn"
const MAX_FILES := 4096
const MAX_BYTES := 256 << 20
## Records of a zip (its directory's end, and an entry in it).
const END_MARK := 0x06054b50
const END_SIZE := 22
const MAX_COMMENT := 0xffff  # after the end record
const ENTRY_MARK := 0x02014b50
const ENTRY_SIZE := 46


## Unpacks `zip` into a new project titled `title`: its id, or "" when it is
## no source. `rename` also puts the title in the source.
static func unpack(projects: CreatorProjects, title: String, zip: PackedByteArray, rename := false) -> String:
	var bytes := unpacked_bytes(zip)
	if bytes < 0 or bytes > MAX_BYTES:
		return ""
	var tmp := OS.get_cache_dir().path_join("webspace-creator-%d.zip" % Time.get_ticks_usec())
	if not CreatorProjects.write_file(tmp, zip):
		return ""
	var reader := ZIPReader.new()
	var id := ""
	if reader.open(tmp) == OK:
		id = projects.create(title, PLACEHOLDER)
		if id != "" and not (_write_files(reader, projects.source_dir(id)) and (not rename or projects.rename(id, title))):
			projects.remove(id)
			id = ""
		reader.close()
	DirAccess.remove_absolute(tmp)
	return id


static func _write_files(reader: ZIPReader, dir: String) -> bool:
	if not CreatorProjects.remove_tree(dir):
		return false
	for f in reader.get_files():
		if is_source_file(f) and not CreatorProjects.write_file(dir.path_join(f), reader.read_file(f)):
			return false
	return FileAccess.file_exists(dir.path_join(CreatorProjects.SOURCE_FILE))


## Whether `path` is a file a source may have: relative, no folder up, no
## hidden part, one of the kinds the server takes.
static func is_source_file(path: String) -> bool:
	if path == "" or path.contains("\\") or path.contains(":") or path.get_extension().to_lower() not in CreatorUpload.KINDS:
		return false
	for part in path.split("/"):
		if part == "" or part.begins_with("."):
			return false
	return true


## The bytes the zip's own directory says its files unpack to (the reader
## makes room for no more than that), or -1 when it has none or too many files.
static func unpacked_bytes(zip: PackedByteArray) -> int:
	var end := zip.size() - END_SIZE
	var last := maxi(end - MAX_COMMENT, 0)
	while end >= last and zip.decode_u32(end) != END_MARK:
		end -= 1
	if end < last:
		return -1
	var n := zip.decode_u16(end + 10)
	var at := zip.decode_u32(end + 16)
	if n > MAX_FILES:
		return -1
	var total := 0
	for i in n:
		if at + ENTRY_SIZE > zip.size() or zip.decode_u32(at) != ENTRY_MARK:
			return -1
		total += zip.decode_u32(at + 24)
		at += ENTRY_SIZE + zip.decode_u16(at + 28) + zip.decode_u16(at + 30) + zip.decode_u16(at + 32)
	return total
