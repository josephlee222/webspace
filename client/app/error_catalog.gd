class_name ErrorCatalog
extends RefCounted
## Every problem the app can show, in plain words: the 11 navigation errors
## from SpaceRuntime and the room problems from PresenceSync. Each kind has an
## icon, a title, a sentence that names the host and says what to do, up to two
## actions, and a tone. describe() fills in the address; screens (ErrorScreen,
## RoomNotice) only lay it out.
##
## To add a kind: add an entry here; test_errors.gd fails if SpaceRuntime
## or PresenceSync can emit a kind with no entry.

## Button labels for action ids.
const ACTIONS := {
	"retry": "Try again",
	"back": "Go back",
	"start_page": "Start page",
	"open_suggestion": "Open suggestion",
	"resume": "Resume download",
	"storage_settings": "Open storage settings",
	"update": "Get the update",
	"copy_details": "Copy details",
	"edit_address": "Edit address",
	"try_https": "Try https://",
	"enter_password": "Join",
	"explore_alone": "Explore alone",
	"keep_exploring": "Keep exploring",
	"leave": "Leave",
	"retry_now": "Retry now",
	"choose_file": "Choose another file",
}

## Where "Get the update" leads.
const UPDATE_URL := "https://github.com/josephlee222/webspace/releases"


## "Get the update": in a browser the page has it, as its server serves the
## app; elsewhere the release page does.
static func get_update() -> void:
	if WebPage.origin() != "":
		WebPage.reload()
	else:
		OS.shell_open(UPDATE_URL)


## Whether a button with action `id` has something to do where the app runs: a
## browser's address is typed in the browser.
static func offers(id: String) -> bool:
	return id != "edit_address" or not WebPage.hosted()


## tone: UiTokens tone of the icon (warn: try later; danger: broken;
## accent: needs you). retry: try again by itself when the network returns.
const ENTRIES := {
	# --- navigation (SpaceRuntime.ERROR_KINDS) ---
	"not_found": {
		"icon": &"search-x", "tone": &"neutral", "title": "Space not found",
		"text": "There's no space at {address}.", "actions": ["open_suggestion", "back"],
	},
	"not_secure": {
		"icon": &"shield-alert", "tone": &"warn", "title": "Not secure",
		"text": "Plain http:// only works on your local network. {host} is on the internet, so it needs https://.",
		"actions": ["try_https", "back"],
	},
	"bad_address": {
		"icon": &"triangle-alert", "tone": &"neutral", "title": "That isn't an address",
		"text": "“{address}” isn't a space address. Type one like example.com/plaza, or pick from your bookmarks.",
		"actions": ["edit_address", "start_page"],
	},
	"network": {
		"icon": &"wifi-off", "tone": &"warn", "title": "Can't reach the server",
		"text": "{host} didn't answer. Check your connection; the server may also be down. We'll try again by ourselves when you're back online.",
		"actions": ["retry", "back"], "retry": true,
	},
	"http_error": {
		"icon": &"server-crash", "tone": &"danger", "title": "The server had a problem",
		"text": "{host} answered with an error. This is on the server's side; try again in a moment.",
		"actions": ["retry", "back"],
	},
	"download": {
		"icon": &"download", "tone": &"warn", "title": "Download stopped",
		# gdlint:ignore = max-line-length
		"text": "The connection to {host} dropped before the space finished downloading. Files that arrived are kept, so trying again picks up where it stopped.",
		"actions": ["resume", "back"], "retry": true,
	},
	"too_large": {
		"icon": &"hard-drive", "tone": &"warn", "title": "This space is too large",
		"text": "It needs more storage than this device allows for spaces. Free some space, or raise the limit in Settings > Storage.",
		"actions": ["storage_settings", "back"],
	},
	"update_needed": {
		"icon": &"circle-arrow-up", "tone": &"accent", "title": "Update needed",
		"text": "This space needs a newer version of Webspace than {version}.", "actions": ["update", "back"],
	},
	"invalid_manifest": {
		"icon": &"file-warning", "tone": &"danger", "title": "This space is broken",
		"text": "Its space.json on {host} couldn't be read, so it can't open. Let the owner know.",
		"actions": ["copy_details", "back"],
	},
	"too_many_redirects": {
		"icon": &"route", "tone": &"danger", "title": "Too many redirects",
		"text": "{host} kept sending us elsewhere and never reached a space.", "actions": ["back", "start_page"],
	},
	"load": {
		"icon": &"box", "tone": &"danger", "title": "Couldn't build the space",
		"text": "The files arrived but the scene failed to load on this device.", "actions": ["retry", "back"],
	},
	# --- in a joined space (PresenceSync.PROBLEM_KINDS); the space stays ---
	"connection_lost": {
		"icon": &"loader-circle", "tone": &"warn", "title": "Connection lost",
		"text": "Reconnecting to {host}…", "actions": ["retry_now"],
	},
	"needs_password": {
		"icon": &"key-round", "tone": &"accent", "title": "Password needed",
		"text": "{title} is protected. Enter the password the owner gave you, or look around on your own.",
		"actions": ["enter_password", "explore_alone"],
	},
	"kicked": {
		"icon": &"user-x", "tone": &"danger", "title": "You were removed",
		"text": "The owner of {title} removed you from the room. You can still look around on your own.",
		"actions": ["keep_exploring", "start_page"],
	},
	"banned": {
		"icon": &"user-x", "tone": &"danger", "title": "You were removed",
		"text": "The owner of {title} removed you from the room and you can't rejoin for a while.",
		"actions": ["keep_exploring", "start_page"],
	},
	"not_allowed": {
		"icon": &"users", "tone": &"neutral", "title": "The room didn't let you in",
		"text": "{title}'s room is closed to you. You can still look around on your own.",
		"actions": ["keep_exploring", "leave"],
	},
	"replaced": {
		"icon": &"users", "tone": &"neutral", "title": "Open somewhere else",
		"text": "You joined {title} from another window or device, so this one left the room.",
		"actions": ["retry_now", "keep_exploring"],
	},
	"app_too_old": {
		"icon": &"circle-arrow-up", "tone": &"accent", "title": "Update to join",
		"text": "{title} needs a newer version of Webspace to join its room. You can still look around on your own.",
		"actions": ["update", "keep_exploring"],
	},
	"room_full": {
		"icon": &"users", "tone": &"accent", "title": "This room is full",
		"text": "{title} has no free places right now. You can look around on your own; we'll join you when a place opens up.",
		"actions": ["keep_exploring", "leave"],
	},
	# --- avatar import (AvatarImporter.Result.error, prefixed "avatar_") ---
	"avatar_too_large": {
		"icon": &"hard-drive", "tone": &"warn", "title": "This file is too large",
		"text": "Avatars can be up to 8 MB so they load quickly on phones. Try a lighter version of the model.",
		"actions": ["choose_file"],
	},
	"avatar_not_avatar": {
		"icon": &"file-warning", "tone": &"danger", "title": "That isn't an avatar file",
		"text": "Pick a VRM file (.vrm) or a rigged 3D model in glTF binary format (.glb).",
		"actions": ["choose_file"],
	},
	"avatar_no_rig": {
		"icon": &"bone", "tone": &"warn", "title": "This model has no skeleton",
		"text": "Avatars need a humanoid skeleton to walk and wave. Export the model with its armature.",
		"actions": ["choose_file"],
	},
	"avatar_over_budget": {
		"icon": &"triangle-alert", "tone": &"warn", "title": "This avatar is too detailed for phones",
		"text": "The lines below show what is over the limit. Lower those in your 3D tool, then import it again.",
		"actions": ["choose_file"],
	},
	"avatar_bones": {
		"icon": &"bone", "tone": &"warn", "title": "Some body bones are missing",
		"text": "We couldn't find the bones listed below, so the avatar can't be animated. Rename them, or export it as VRM.",
		"actions": ["choose_file"],
	},
	"avatar_unreadable": {
		"icon": &"file-warning", "tone": &"danger", "title": "This file couldn't be read",
		"text": "It looks like a 3D model, but this device couldn't load it. It may be damaged or use features we don't support yet.",
		"actions": ["choose_file"],
	},
}


## The creator API's answers (Publish, Test on server, invites) in plain words,
## by error code. The server's own message, more exact, is shown where it names
## what to change.
const CREATOR := {
	"network": "Couldn't reach {host}. Check your connection and try again.",
	"no_key": "This app has no key for {host} yet. Open a space there once, then try again.",
	"bad_signature": "{host} didn't accept this app's sign-in. Try again.",
	"unauthorized": "{host} didn't accept this app's sign-in. Try again.",
	"banned": "{host} has banned this app's key.",
	"forbidden": "{host} didn't allow that.",
	"not_found": "That space is no longer on {host}.",
	"conflict": "Someone published a newer version on {host}.",
	"busy": "{host} is busy building another space. Try again in a moment.",
	"limit": "You've reached a limit on {host}.",
	"too_big": "The space is too big to upload to {host}.",
	"error": "Something went wrong on {host}. Try again later.",
}
## Codes whose server message says what to change ("/garden is taken").
const CREATOR_SHOWS_MESSAGE := ["forbidden", "limit", "conflict", "too_big", "bad_request", "local", "not_creator"]


## A creator API answer ({error, message}) as one sentence for `host`.
static func creator_text(r: Dictionary, host: String) -> String:
	var code := String(r.get("error", "error"))
	var message := String(r.get("message", "")).strip_edges()
	if code in CREATOR_SHOWS_MESSAGE and message != "":
		return message.left(1).to_upper() + message.substr(1) + ("" if message.ends_with(".") else ".")
	var text: String = CREATOR.get(code, CREATOR.error)
	return TranslationServer.translate(text).format({"host": host})


static func _app_version() -> String:
	var v := str(ProjectSettings.get_setting("application/config/version", ""))
	return v if v != "" else TranslationServer.translate("this one")


static func has(kind: String) -> bool:
	return ENTRIES.has(kind)


## The entry for `kind` filled in for `address`. `context` may carry title
## (the space's), suggestion (for not_found), status and version.
static func describe(kind: String, address: String, message := "", context := {}) -> Dictionary:
	var e: Dictionary = ENTRIES.get(kind, {
		"icon": &"triangle-alert", "tone": &"danger", "title": "Couldn't open this space",
		"text": "Something went wrong opening {address}.", "actions": ["retry", "back"],
	})
	var host := host_of(address)
	var title: String = context.get("title", "")
	var fill := {
		"address": address.trim_prefix("https://"),
		"host": host if host != "" else TranslationServer.translate("The server"),
		"title": title if title != "" else TranslationServer.translate("This space"),
		"version": context.get("version", _app_version()),
	}
	# Translated before filling in, so a catalogue finds the sentence.
	var text: String = TranslationServer.translate(String(e.text)).format(fill)
	var actions: Array = (e.actions as Array).duplicate()
	var suggestion: String = context.get("suggestion", "")
	if kind == "not_found":
		if suggestion != "":
			text = TranslationServer.translate("%s Did you mean %s?") % [text, suggestion.trim_prefix("https://")]
		else:
			actions.erase("open_suggestion")
	if kind == "needs_password" and message == "wrong":
		text = TranslationServer.translate("That password didn't work. Try again, or look around on your own.")
	var details := kind
	if message != "" and message != "wrong":
		details += " · " + message
	if address != "":
		details += " · " + address
	return {
		"kind": kind, "icon": e.icon, "tone": e.tone, "title": e.title, "text": text,
		"actions": actions, "details": details, "retry": e.get("retry", false), "suggestion": suggestion,
	}


## Host (and port, when not the default) of an address, "" if none.
static func host_of(address: String) -> String:
	var a := address.strip_edges()
	if "://" in a:
		a = a.get_slice("://", 1)
	return a.get_slice("/", 0).get_slice("#", 0).get_slice("?", 0)


## The address in `candidates` closest to `address` (a typo away), or "".
## Compares without the scheme, fragment and trailing slash.
static func closest(address: String, candidates: PackedStringArray) -> String:
	var want := _norm(address)
	if want == "":
		return ""
	var best := ""
	var best_d := maxi(2, want.length() / 6) + 1
	for c in candidates:
		var n := _norm(c)
		if n == "" or n == want:
			continue
		var d := _distance(want, n, best_d)
		if d < best_d:
			best_d = d
			best = c.get_slice("#", 0)
	return best


static func _norm(a: String) -> String:
	a = a.strip_edges().to_lower().get_slice("#", 0)
	if "://" in a:
		a = a.get_slice("://", 1)
	return a.trim_suffix("/")


## Levenshtein distance, giving up (returning `cap`) once it exceeds `cap`.
static func _distance(a: String, b: String, cap: int) -> int:
	if absi(a.length() - b.length()) >= cap:
		return cap
	var prev := PackedInt32Array()
	prev.resize(b.length() + 1)
	for j in b.length() + 1:
		prev[j] = j
	for i in range(1, a.length() + 1):
		var cur := PackedInt32Array()
		cur.resize(b.length() + 1)
		cur[0] = i
		var row_min := i
		for j in range(1, b.length() + 1):
			var cost := 0 if a.unicode_at(i - 1) == b.unicode_at(j - 1) else 1
			cur[j] = mini(mini(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + cost)
			row_min = mini(row_min, cur[j])
		if row_min >= cap:
			return cap
		prev = cur
	return prev[b.length()]
