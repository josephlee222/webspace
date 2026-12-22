class_name VisitModel
extends ScreenModel
## "Who is visiting?", the first question in a browser: a new name and avatar,
## or the same person as in the app (`code`).

## The person said who they are.
signal answered

## The app's code, shared with Settings > Identity.
var code: AppCodeModel:
	get:
		return Router.model(&"app_code") as AppCodeModel


func fields() -> Dictionary:
	return Newcomer.fields()


## The server the browser will know the person on.
func host() -> String:
	return WebPage.origin().get_slice("://", 1)


## This browser keeps nothing: the next visit asks again.
func forgets() -> bool:
	return WebStorage.blocked()


func go_in(display_name: String, avatar: StringName) -> void:
	Newcomer.answer(display_name, avatar)
	answered.emit()
