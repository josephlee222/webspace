class_name DownloadScreen
extends Screen
## Asks before a large download on mobile data (review U8; a Screen since
## S3). A kit Dialog, which registers itself with UiStack; Back, Esc and a
## tap outside decline.
##
## Router.open(&"download", {url, title, bytes}); the answer comes from
## DownloadModel.answered.

## The open question (tests).
var dialog: Dialog


func make_model() -> ScreenModel:
	return DownloadModel.new()


func enter(args: Dictionary) -> void:
	model.ask(args.get("url", ""), args.get("title", ""), int(args.get("bytes", 0)))


func present() -> void:
	_decline_open()  # asked again (another space): the old question is declined
	dialog = Dialog.confirm(model.heading(), model.body(), "Download")
	dialog.chosen.connect(_on_chosen, CONNECT_ONE_SHOT)
	dialog.open()


func conceal() -> void:
	_decline_open()


## Closed by the app, not answered: decline.
func _decline_open() -> void:
	if dialog and dialog.is_open():
		dialog.chosen.disconnect(_on_chosen)
		dialog.close()
		model.answer(false)
	dialog = null


func _on_chosen(id: StringName, _text: String) -> void:
	dialog = null
	close()
	model.answer(id == &"ok")
