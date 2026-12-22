extends GutTest
## The portal card among the rest of the HUD: it keeps off the round buttons,
## and Enter goes through the portal rather than opening the chat.

const AppHost := preload("res://tests/helpers/app_host.gd")

const SETTINGS := "user://test_portal_card_in_hud.cfg"

var _app: Node
var _portal: Portal


func before_each() -> void:
	_app = await AppHost.in_plaza(self, SETTINGS, Vector2i(960, 540))
	_portal = Portal.new()
	_portal.target = "http://192.168.1.1/gallery"  # plain http on another server: the card waits
	_portal.title = "Gallery"


func after_each() -> void:
	_portal.free()
	DirAccess.remove_absolute(SETTINGS)


func test_card_is_low_and_ends_before_the_round_buttons() -> void:
	_app.chat.people_button.visible = true  # someone else is here: a wider cluster
	await wait_process_frames(3)
	_app.runtime.portal_entered.emit(_portal)
	var card: PortalCard = _app.shell.portal_card
	Motion.finish_now(card.panel)
	await wait_process_frames(3)
	var r := card.panel.get_global_rect()
	var buttons: Rect2 = _app.hud.thumb_area
	assert_gt(buttons.size.x, 100.0, "two buttons side by side")
	assert_lt(r.end.x, buttons.position.x, "card %s, buttons %s" % [r, buttons])
	assert_almost_eq(r.size.y, card.panel.get_combined_minimum_size().y, 1.0, "as tall as its content")
	assert_lt(r.size.y, 200.0, "and no taller")


func test_enter_goes_through() -> void:
	_app.chat.model.in_room = true
	_app.runtime.portal_entered.emit(_portal)
	watch_signals(_app.shell.portal_card.model)
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.pressed = true
	_app.get_viewport().push_input(enter)
	assert_signal_emitted(_app.shell.portal_card.model, "going")
	assert_false(_app.chat.is_typing(), "the chat stays closed")
