extends GutTest
## The editor's space settings (0.4.0 M24-B): sky horizon and weather in
## voxspace.json's manifest.environment (CreatorLook), and the inspector's
## Space section.


func test_horizon_round_trip() -> void:
	var env := {"skybox": {"preset": "pastel", "horizon": "hills"}}
	assert_eq(CreatorLook.horizon(env), &"hills")
	CreatorLook.set_horizon(env, &"megacity")
	assert_eq(env.skybox, {"preset": "pastel", "horizon": "city", "skyline": "megacity"},
		"older apps keep a city skyline")
	assert_eq(CreatorLook.horizon(env), &"megacity")
	CreatorLook.set_horizon(env, &"trees")
	assert_eq(env.skybox, {"preset": "pastel", "horizon": "trees"})
	CreatorLook.set_horizon(env, &"none")
	assert_eq(env.skybox, {"preset": "pastel"})
	assert_eq(CreatorLook.horizon({}), &"none")
	assert_eq(CreatorLook.horizon({"skybox": {"horizon": "castle"}}), &"none")


func test_weather_levels() -> void:
	var env := {}
	assert_eq(CreatorLook.rain_level(env), 0)
	CreatorLook.set_rain_level(env, 2)
	assert_eq(env.weather, {"rain": CreatorLook.RAIN_LEVELS[2]})
	assert_eq(CreatorLook.rain_level({"weather": {"rain": 0.9}}), 3, "the nearest level")
	env.weather["wind"] = 5
	CreatorLook.set_rain_level(env, 0)
	assert_eq(env.weather, {"wind": 5}, "dry keeps the wind")
	env.weather.erase("wind")
	CreatorLook.set_rain_level(env, 0)
	assert_false(env.has("weather"), "nothing left: no weather at all")


func test_the_inspector_shows_and_picks() -> void:
	var view := CreatorSpaceSettings.new()
	add_child_autofree(view)
	var picked := []
	view.horizon_picked.connect(func(h: StringName) -> void: picked.append(h))
	view.rain_picked.connect(func(i: int) -> void: picked.append(i))
	view.horizon.control.buttons[4].pressed.emit()
	view.weather.control.buttons[1].pressed.emit()
	assert_eq(picked, [&"megacity", 1])


func test_the_editor_shows_the_look_visitors_see() -> void:
	# The editor's sky goes through the app's manifest reader (it once sent
	# a "scene" the reader refuses, so the editor never showed the sky).
	var env := {"skybox": {"preset": "night"}}
	CreatorLook.set_horizon(env, &"megacity")
	CreatorLook.set_rain_level(env, 3)
	var m := AppCreator.look_manifest("My garden", env)
	assert_false(m.is_empty())
	assert_eq(m.look.skybox.skyline, "megacity")
	assert_eq(m.look.weather.rain, 1.0)
	assert_false(AppCreator.look_manifest("", {}).is_empty(), "a space with no look yet")
