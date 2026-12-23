class_name CreatorRemix
extends RefCounted
## Who may remix the open project's published space, who asks to and who was
## allowed (docs/creating.md "Remixing"): the Publish sheet's part of it, over
## what CreatorPublisher last read of the space. Each choice counts at once.

const NOBODY := "nobody"
const ALLOWED := "allowed"
const ANYONE := "anyone"

var publisher: CreatorPublisher
## Whether remixes name this person, until the server says.
var _credit := true


func _init(p: CreatorPublisher) -> void:
	publisher = p


func _view() -> Dictionary:
	return publisher.space.get("remix", {}) if publisher.space.get("remix") is Dictionary else {}


## The server lets this person choose (an editor can't; an older server has
## no remixing).
func can_choose() -> bool:
	return bool((publisher.space.get("can", {}) as Dictionary).get("remix", false))


func who() -> String:
	return String(_view().get("who", NOBODY))


func takes_requests() -> bool:
	return can_choose() and who() == ALLOWED


## Whether the credits of remixes name this person.
func credited() -> bool:
	return String(_view().get("name", "")) != "" if who() != NOBODY else _credit


## The name the credits show, or would.
func credit_name() -> String:
	var kept := String(_view().get("name", ""))
	return kept if kept != "" else my_name()


## The name others see, from Settings.
static func my_name() -> String:
	return String(Settings.get_value(UserSettings.DISPLAY_NAME))


## Open requests, the oldest first: [{key, name, message, when}].
func asks() -> Array[Dictionary]:
	return _people("asks")


## Who may remix it: [{key, name, message (none), when}].
func allowed() -> Array[Dictionary]:
	return _people("allowed")


func _people(key: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for a: Variant in _view().get(key, []):
		if a is Dictionary:
			var k := String(a.get("key", ""))
			var called := String(a.get("name", ""))
			out.append({key = k, name = called if called != "" else CreatorPublisher.short_key(k),
				message = String(a.get("message", "")), when = CreatorPublisher.when(String(a.get("at", "")))})
	return out


## Lets nobody, the people allowed or anyone remix the space.
func choose(to: String) -> Dictionary:
	return await _save(to, credited())


func set_credited(on: bool) -> Dictionary:
	return await _save(who(), on)


func _save(to: String, named: bool) -> Dictionary:
	_credit = named
	return await publisher.change_space(func(s: CreatorServer, id: String) -> Dictionary:
		return await s.set_remix(id, to, my_name() if named and to != NOBODY else ""))


## Allow or Not now for a request; taking it back for someone allowed.
func answer(key: String, allow: bool) -> Dictionary:
	return await publisher.change_space(func(s: CreatorServer, id: String) -> Dictionary:
		return await s.answer_remix(id, key, allow))
