class_name AppCodeView
extends VBoxContainer
## "Have the app?": the QR code that lets a browser be the same person as in the
## app, over an AppCodeModel. On a phone, a button that opens the app instead.

const SPINNER_DP := 32.0

var qr: QrCode
var spinner: Spinner
var problem_label: Label
var again_button: Button
var open_button: Button

var _model: AppCodeModel
var _code: Control


func _init(model: AppCodeModel) -> void:
	_model = model
	name = "AppCode"
	B.spacing(self, &"sm")
	var phone := model.on_phone
	var how := Text.wrapped("Open the app to be the same person here, with your coins and roles." if phone
		else "Scan this with your phone's camera and open it in the app, to be the same person here, with your coins and roles.", &"small")
	qr = QrCode.new()
	spinner = Spinner.new()
	B.size(spinner, SPINNER_DP, SPINNER_DP)
	problem_label = B.named(Text.wrapped("", &"small", &"danger"), "Problem") as Label
	again_button = B.named(B.button("Show a new code", &"outline", model.again), "Again") as Button
	open_button = B.named(B.button("Open the app" if phone else "Open the app here",
		&"tonal" if phone else &"plain", model.open_app, &"accent"), "OpenApp") as Button
	var note := Text.wrapped("It hands over your key for this server only. Never type your recovery phrase into a web page.", &"caption")
	_code = B.align(B.stack([qr, B.align(spinner)]), &"start", &"start")
	B.add(self, [how, _code, problem_label, B.align(again_button, &"start"),
		B.align(open_button, &"start"), note])


func _ready() -> void:
	Bind.changed(self, _model, render)


func render() -> void:
	qr.modules = _model.modules()
	spinner.visible = _model.is_loading()
	problem_label.text = _model.problem()
	problem_label.visible = problem_label.text != ""
	again_button.visible = problem_label.visible
	_code.visible = not _model.on_phone and not problem_label.visible
	open_button.disabled = qr.modules.is_empty()
