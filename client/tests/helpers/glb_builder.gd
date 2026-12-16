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
