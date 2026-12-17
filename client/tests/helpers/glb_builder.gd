extends RefCounted
## Builds a small .glb from a glTF JSON dictionary (no buffers), for tests
## that need particular nodes and extensions without a sample file.


static func build(doc: Dictionary) -> PackedByteArray:
	var json := JSON.stringify(doc).to_utf8_buffer()
	while json.size() % 4 != 0:
		json.append(0x20)  # the JSON chunk is padded with spaces
	var out := PackedByteArray()
	out.resize(20)
	out.encode_u32(0, 0x46546C67)  # "glTF"
	out.encode_u32(4, 2)
	out.encode_u32(8, 20 + json.size())
	out.encode_u32(12, json.size())
	out.encode_u32(16, 0x4E4F534A)  # "JSON"
	out.append_array(json)
	return out


## A space with named spawn points and OMI_link portals.
## spawns: {name: [x, y, z]}; links: [{name, uri, at: [x, y, z], title?}]
static func space(spawns: Dictionary, links: Array) -> PackedByteArray:
	var nodes: Array = []
	var used: Array[String] = ["OMI_spawn_point"]
	for n: String in spawns:
		nodes.append({
			"name": n,
			"translation": spawns[n],
			"extensions": {"OMI_spawn_point": {"title": n}},
		})
	for l: Dictionary in links:
		var node := {
			"name": l.name,
			"translation": l.get("at", [0, 0, 0]),
			"extensions": {"OMI_link": {"uri": l.uri}},
		}
		if l.has("title"):
			node["extras"] = {"ws:title": l.title}
		nodes.append(node)
		if not used.has("OMI_link"):
			used.append("OMI_link")
	var roots: Array = []
	for i in nodes.size():
		roots.append(i)
	return build({
		"asset": {"version": "2.0", "generator": "webspace tests"},
		"extensionsUsed": used,
		"scene": 0,
		"scenes": [{"nodes": roots}],
		"nodes": nodes,
	})


## Like build(), with a binary chunk (buffer 0) holding `bin`.
static func build_bin(doc: Dictionary, bin: PackedByteArray) -> PackedByteArray:
	var body := bin.duplicate()
	while body.size() % 4 != 0:
		body.append(0)
	doc["buffers"] = [{"byteLength": body.size()}]
	var out := build(doc)
	var head := PackedByteArray()
	head.resize(8)
	head.encode_u32(0, body.size())
	head.encode_u32(4, 0x004E4942)  # "BIN"
	out.append_array(head)
	out.append_array(body)
	out.encode_u32(8, out.size())
	return out


## A scene whose nodes may use mesh 0, one triangle; with `png`, the
## triangle's material shows that image through a sampler with mipmaps.
## nodes: glTF node dictionaries (give "mesh": 0 to draw the triangle);
## nodes no other node lists as a child are the scene's roots.
static func with_triangle(nodes: Array, png := PackedByteArray()) -> PackedByteArray:
	var bin := PackedByteArray()
	bin.resize(36)
	var corners := [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0)]
	for i in 3:
		bin.encode_float(i * 12, corners[i].x)
		bin.encode_float(i * 12 + 4, corners[i].y)
		bin.encode_float(i * 12 + 8, corners[i].z)
	var children := {}
	for n: Dictionary in nodes:
		for c in n.get("children", []):
			children[int(c)] = true
	var roots: Array = []
	for i in nodes.size():
		if not children.has(i):
			roots.append(i)
	var views: Array = [{"buffer": 0, "byteOffset": 0, "byteLength": 36}]
	var primitive := {"attributes": {"POSITION": 0}}
	var doc := {
		"asset": {"version": "2.0", "generator": "webspace tests"},
		"scene": 0,
		"scenes": [{"nodes": roots}],
		"nodes": nodes,
		"accessors": [{
			"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3",
			"min": [0, 0, 0], "max": [1, 1, 0],
		}],
		"bufferViews": views,
		"meshes": [{"primitives": [primitive]}],
	}
	if not png.is_empty():
		views.append({"buffer": 0, "byteOffset": 36, "byteLength": png.size()})
		bin.append_array(png)
		doc["images"] = [{"bufferView": 1, "mimeType": "image/png"}]
		doc["samplers"] = [{"magFilter": 9728, "minFilter": 9986}]
		doc["textures"] = [{"source": 0, "sampler": 0}]
		doc["materials"] = [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}}]
		primitive["material"] = 0
	return build_bin(doc, bin)
