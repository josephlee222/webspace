class_name DownloadModel
extends ScreenModel
## The "Download on mobile data?" question (review U8; a Screen since S3):
## which space, how big, and the answer. Main opens the route and awaits
## `answered`.

signal answered(ok: bool)

var url := ""
var title := ""
var bytes := 0


func ask(space_url: String, space_title: String, size_bytes: int) -> void:
	url = space_url
	title = space_title
	bytes = size_bytes
	notify_changed()


func heading() -> String:
	return tr("Download %s on mobile data?") % String.humanize_size(bytes)


func body() -> String:
	var name_ := title if title != "" else Places.host_of(url)
	return tr("%s needs up to %s. Wi-Fi saves your data plan.") % [name_, String.humanize_size(bytes)]


func answer(ok: bool) -> void:
	answered.emit(ok)
