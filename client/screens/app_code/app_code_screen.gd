class_name AppCodeScreen
extends Screen
## Settings > Identity in a browser: become the person you are in the app. A kit
## Dialog around the code (AppCodeView); it closes when the app has answered
## (AppVisit).

var dialog: Dialog
var view: AppCodeView


func make_model() -> ScreenModel:
	return AppCodeModel.new()


func present() -> void:
	model.start()
	view = AppCodeView.new(model)
	dialog = Dialog.make("Be the same person as in the app", "What this browser saved here so far stays with who you are now.")
	dialog.add_content(view)
	dialog.add_action(Dialog.CANCEL, "Close")
	dialog.chosen.connect(func(_id: StringName, _text: String) -> void: close(), CONNECT_ONE_SHOT)
	dialog.open()


func conceal() -> void:
	model.stop()
	if dialog and dialog.is_open():
		dialog.close()
	dialog = null
