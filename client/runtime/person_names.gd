class_name PersonNames
## The names people see for each other: a name two people use gets a short tag
## from each one's key, so nobody can pass as another person. People, chat
## and name tags all use it.

## Letters for key tags: no 0/o, 1/l/i or u, which read alike.
const TAG_ALPHABET := "23456789abcdefghjkmnpqrstvwxyz"
const TAG_CHARS := 5


## A person's short tag ("#k3f9q"), the same wherever they go: from the
## SHA-256 of their key, 5 characters of 30 (24 million tags).
static func key_tag(key: String) -> String:
	var h := key.sha256_buffer()
	var tag := "#"
	for i in TAG_CHARS:
		tag += TAG_ALPHABET[h[i] % TAG_ALPHABET.length()]
	return tag


## id -> name to show for `users` ([{id, name, key}]): a name that two of
## them use (in any case) gets each one's key tag.
static func shown(users: Array) -> Dictionary:
	var count := {}
	for u: Dictionary in users:
		var n := String(u.get("name", "")).strip_edges().to_lower()
		count[n] = int(count.get(n, 0)) + 1
	var out := {}
	for u: Dictionary in users:
		var n := String(u.get("name", ""))
		if int(count.get(n.strip_edges().to_lower(), 0)) > 1:
			var key := String(u.get("key", ""))
			n += " " + (key_tag(key) if key != "" else "#%d" % int(u.id))
		out[int(u.id)] = n
	return out
