class_name SiteModel
extends ScreenModel
## The site panel's data: what the address's lock knows about the open space.
## Its connection (https, http or a file on this device), the server, whether
## the room is joined and how many are in it, or that the space failed. The app
## passes it all on open (AppCommands). A space from a server offers that
## server's other spaces.

## Spaces on this server: `origin` is the server, `here` the open space's path.
signal spaces_requested(origin: String, here: String)
## About this space.
signal info_requested

## How the space came (SpaceModel.Site): https, http, a file, failed.
var kind := SpaceModel.Site.NONE
var url := ""
var file := ""
var in_room := false
var people := 0


func set_from(args: Dictionary) -> void:
	url = args.get("url", "")
	file = args.get("file", "")
	in_room = args.get("in_room", false)
	people = int(args.get("people", 0))
	kind = SpaceModel.site_of(url, file, args.get("failed", false))
	notify_changed()


func icon() -> StringName:
	return SpaceModel.SITE_LOOK[kind]["icon"]


## The panel's disc: a secure connection is good news, the rest as the
## address field shows them.
func tone() -> StringName:
	return &"good" if kind == SpaceModel.Site.SECURE else SpaceModel.SITE_LOOK[kind]["tone"]


func title() -> String:
	return SpaceModel.site_title(kind) if kind != SpaceModel.Site.NONE else tr("Nothing open")


## What the connection means for the person, in a sentence.
func detail() -> String:
	match kind:
		SpaceModel.Site.SECURE:
			return tr("What this space sends, chat included, is encrypted on the way.")
		SpaceModel.Site.INSECURE:
			return tr("This space is sent unencrypted (http://). Anyone on the same network can see it and your chat.")
		SpaceModel.Site.FILE:
			return tr("Opened from a file, so there is no server and no room.")
		SpaceModel.Site.FAILED:
			return tr("The server did not give the space. The page below says why.")
	return ""


## The server's host and port, "" for a file.
func server() -> String:
	return Places.host_of(url) if url != "" else ""


## The room line: who is here, or that there is none.
func room() -> String:
	if kind in [SpaceModel.Site.FILE, SpaceModel.Site.NONE, SpaceModel.Site.FAILED]:
		return ""
	if not in_room:
		return tr("No room: you are on your own here")
	return tr_n("Joined · %d person here", "Joined · %d people here", people) % people


## The space came from a server whose spaces can be listed.
func has_spaces() -> bool:
	return kind in [SpaceModel.Site.SECURE, SpaceModel.Site.INSECURE] and ServerSpaces.origin_of(url) != ""


func open_spaces() -> void:
	spaces_requested.emit(ServerSpaces.origin_of(url), ServerSpaces.path_of(url))


## A space is open to tell about.
func has_info() -> bool:
	return kind not in [SpaceModel.Site.NONE, SpaceModel.Site.FAILED]


func open_info() -> void:
	info_requested.emit()


## What the address row shows: the address, or the file's path.
func address() -> String:
	return file if kind == SpaceModel.Site.FILE else url
