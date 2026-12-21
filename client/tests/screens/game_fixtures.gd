class_name GameFixtures
extends RefCounted
## Screen catalog states for spaces that run logic: panes, the quiz, NPCs,
## the free area, the game kit and the farm. ScreenFixtures.STATES lists
## them; ScreenFixtures.build calls here for a builder it doesn't have.

var f: ScreenFixtures


func _init(fixtures: ScreenFixtures) -> void:
	f = fixtures


## v0.2 M11-A: a quiz pane opened in its sheet (a question, a countdown
## held at 12 s, four answers, one picked).
func space_pane_sheet() -> Node:
	return await _pane_space(false)


## A personal pane: the room showed it to this visitor alone, so it opened
## by itself.
func space_pane_personal() -> Node:
	return await _pane_space(true)


const QUIZ_PANE := {
	"format": "webspace-pane/1", "size": [4, 2.25], "title": "Question {{vars.round}} of 5",
	"blocks": [
		{"heading": "{{data.question}}"},
		{"row": [{"text": "Pick one before the time runs out. Keys **1** to **4** work too."},
			{"countdown": "question", "seconds": 20}]},
		{"choices": "data.options", "name": "answer", "columns": 2, "selected": "me.answer"},
	],
}
const MINE_PANE := {
	"format": "webspace-pane/1", "size": [2, 1.5], "title": "Your round",
	"blocks": [
		{"text": "You picked **{{data.pick}}**. The answer shows when the time is up."},
		{"progress": "data.answered", "of": "data.players"},
		{"table": "data.scores", "columns": ["name", "score"]},
	],
}


func _pane_space(personal: bool) -> Node:
	var main := await f._space()
	var logic: SpaceLogic = main.effects.logic
	logic.presence.state = "joined"  # held: no room runs in the catalog
	logic.use(LogicDef.parse(JSON.stringify({
		format = "webspace-logic/1",
		panes = {quiz = {document = "panes/quiz.json"}, mine = {document = "panes/mine.json"}},
	})))
	var panes: SpacePanes = main.effects.panes
	for pane: String in {"quiz": QUIZ_PANE, "mine": MINE_PANE}:
		var doc: Dictionary = QUIZ_PANE if pane == "quiz" else MINE_PANE
		panes.put_document(pane, SpacePanes.parse_document(JSON.stringify(doc).to_utf8_buffer()).get("document", {}))
	# Key hints on desktop, none on touch phones (held, so every run matches).
	InputMode.current = InputMode.Kind.TOUCH if Ui.is_compact(main.get_viewport()) else InputMode.Kind.MOUSE
	var app_panes: AppPanes = main.hud_controller.panes
	app_panes.model("quiz").clock = func() -> int: return 1_000  # 12 s left on every run
	var me := {answer = "Mars"} if not personal else {}
	var state := {
		type = "logic", full = true, vars = {round = 2.0},
		players = {logic.presence.your_id: me},
		timers = {question = {running = true, end_ms = 13_000}},
		panes = {quiz = {visible = true, data = {question = "Which planet is known as the red planet?",
			options = ["Venus", "Mars", "Jupiter", "Saturn"]}}},
	}
	if personal:
		state.personal = {mine = {visible = true, data = {pick = "Mars", answered = 3, players = 5,
			scores = [{name = "Ada", score = 3}, {name = "Bo", score = 2}, {name = "Cy", score = 2}]}}}
	logic.handle(state)
	if not personal:
		app_panes.open("quiz")
	await f._frames(10)
	return main


## v0.2 M11-B: the quiz sample's own answer sheet (samples/quiz/panes),
## as it opens by itself when a question starts: picked, waiting.
func space_quiz_answer() -> Node:
	return await _quiz_space(false)


## The same sheet at the reveal: the right answer ticked, a wrong pick crossed.
func space_quiz_reveal() -> Node:
	return await _quiz_space(true)


func _quiz_space(revealed: bool) -> Node:
	var main := await f._space()
	var logic: SpaceLogic = main.effects.logic
	logic.presence.state = "joined"  # held: no room runs in the catalog
	var dir := TestSamples.quiz_dir()
	logic.use(LogicDef.parse(FileAccess.get_file_as_string(dir.path_join("logic.json"))))
	var bytes := FileAccess.get_file_as_bytes(dir.path_join("panes/answer.json"))
	main.effects.panes.put_document("answer", SpacePanes.parse_document(bytes).get("document", {}))
	InputMode.current = InputMode.Kind.TOUCH if Ui.is_compact(main.get_viewport()) else InputMode.Kind.MOUSE
	var app_panes: AppPanes = main.hud_controller.panes
	app_panes.model("answer").clock = func() -> int: return 1_000  # 12 s left on every run
	var options := []
	for i in 4:
		options.append({text = ["Atlantic", "Indian", "Arctic", "Pacific"][i], value = "abcd"[i]})
	var data := {number = 3.0, of = 8.0, question = "What is the largest ocean on Earth?", options = options,
		picked = "b", correct = "", status = "Locked in. Waiting for the others…"}
	if revealed:
		data.merge({correct = "d", status = "Not this time: the answer was Pacific."}, true)
	logic.handle({
		type = "logic", full = true, machines = {quiz = "reveal" if revealed else "asking"},
		timers = {question = {running = not revealed, end_ms = 13_000}},
		personal = {answer = {visible = true, data = data}},
	})
	await f._frames(10)
	return main


## v0.3 M17-B: the plaza's greeter talking to you: its line in a bubble
## over its head, and its dialogue pane (portrait, name, NPC chip, replies).
func space_npc_dialogue() -> Node:
	var main := await f._space()
	var logic: SpaceLogic = main.effects.logic
	logic.presence.state = "joined"  # held: no room runs in the catalog
	var dir := TestSamples.plaza_glb().get_base_dir()
	logic.use(LogicDef.parse(FileAccess.get_file_as_string(dir.path_join("logic.json"))))
	var bytes := FileAccess.get_file_as_bytes(dir.path_join("panes/greeter.json"))
	main.effects.panes.put_document("greeter_chat", SpacePanes.parse_document(bytes).get("document", {}))
	InputMode.current = InputMode.Kind.TOUCH if Ui.is_compact(main.get_viewport()) else InputMode.Kind.MOUSE
	var now_ms := int(logic.npcs.clock.call() * 1000.0)
	logic.handle({
		type = "logic", full = true, personal = {greeter_chat = {visible = true, data = {}}},
		npcs = {greeter = {visible = true, position = Vector3(3, 0, 22), yaw = 125.0, gesture = "",
			say = "Hi Ada, welcome to the plaza! Talk to me if you'd like a guide.", say_start_ms = now_ms}},
	})
	await f._frames(10)
	return main


## v0.4.0 R.19 (mockup board 7): Pip's conversation open, a space's notice
## and the backup nudge in the free area's top lane (beside the phone's
## bar, left of the panel), never over the panel or the bar.
func space_free_area() -> Node:
	var main := await space_npc_dialogue()
	Snackbar.notice("This space saves your progress. Back up your identity so you can't lose it with this device.",
		"Back up")
	Snackbar.from_source("Plaza", "Ada switched the fountain on")
	await f._frames(4)
	for n in Snackbar.notices():
		Motion.finish_now(n)
	await f._frames(2)
	return main


## v0.3 M18-A: a game's HUD stats under the top bar, and a personal pane
## that lists your plots (each), says when you have none (if) and greys
## Harvest until a crop is ready (enabled).
const PLOTS_PANE := {
	"format": "webspace-pane/1", "title": "Your plots",
	"blocks": [
		{"text": "No plots yet: buy one from Mabel", "if": "!me.plots"},
		{"each": "me.plots", "as": "plot", "blocks": [
			{"row": [
				{"icon": "sprout", "size": 28},
				{"text": "**{{plot.crop}}** · {{plot.status}}"},
				{"button": "Harvest", "name": "harvest", "value": "{{plot.index}}", "enabled": "plot.ready", "width": 0.3},
			], "valign": "center", "gap": "md", "style": "card", "pad": "md"},
		]},
		{"text": "Crops keep growing while you're away.", "style": "plain"},
	],
}


func space_game_kit() -> Node:
	var main := await f._space()
	var logic: SpaceLogic = main.effects.logic
	logic.presence.state = "joined"  # held: no room runs in the catalog
	logic.use(LogicDef.parse(JSON.stringify({
		format = "webspace-logic/1",
		panes = {plots = {document = "panes/plots.json"}},
		hud = [{icon = "coins", label = "coins", value = "me.coins"},
			{icon = "leaf", label = "in basket", value = "me.basket"}, {icon = "trophy", label = "harvests", value = "me.harvests"}],
	})))
	var panes: SpacePanes = main.effects.panes
	panes.put_document("plots", SpacePanes.parse_document(JSON.stringify(PLOTS_PANE).to_utf8_buffer()).get("document", {}))
	InputMode.current = InputMode.Kind.TOUCH if Ui.is_compact(main.get_viewport()) else InputMode.Kind.MOUSE
	logic.handle({
		type = "logic", full = true,
		players = {logic.presence.your_id: {coins = 120.0, basket = 3.0, harvests = 14.0, plots = [
			{index = 4, crop = "Carrot", status = "ready to pick", ready = true},
			{index = 5, crop = "Tomato", status = "ready in 6 min", ready = false},
		]}},
		personal = {plots = {visible = true, data = {}}},
	})
	await f._frames(10)
	return main


## v0.3 M18-B: the farm sample's own logic.json and panes (samples/farm),
## its HUD chips and the data its rules would send. Mabel's portrait comes
## from npcs/mabel.vrm, which `build.py screens` generates first.
func _farm(personal: Dictionary, npcs := {}, coins := 86) -> Node:
	var me := {coins = float(coins), in_basket = 4.0 if coins == 86 else 0.0}
	return await _sample(TestSamples.farm_dir(), personal, npcs, me)


## A sample space's own logic.json and panes (personal: pane -> its state),
## with `me` as this player's variables; NPC portraits render from their
## models in the sample folder, which `build.py screens` generates first.
func _sample(dir: String, personal: Dictionary, npcs: Dictionary, me: Dictionary, images := []) -> Node:
	var main := await f._space()
	var logic: SpaceLogic = main.effects.logic
	logic.presence.state = "joined"  # held: no room runs in the catalog
	# The sample's files stand in for the asset cache (as build.py shots does).
	var fetch_file := func(url: String, _sha: String, _size: int, _prio: int, _origins: Array, _max: int) -> Dictionary:
		return {ok = FileAccess.file_exists(url), path = url, pin = url.sha256_text()}
	var in_folder := func(ref: String) -> String: return dir.path_join(ref)
	for part: Object in [logic.sets, logic.npcs]:
		part.set(&"fetch", fetch_file)
		part.set(&"resolve", in_folder)
	logic.use(LogicDef.parse(FileAccess.get_file_as_string(dir.path_join("logic.json"))))
	var panes: SpacePanes = main.effects.panes
	for pane: String in personal:
		var doc: String = logic.def.panes[pane].document
		var bytes := FileAccess.get_file_as_bytes(dir.path_join(doc))
		panes.put_document(pane, SpacePanes.parse_document(bytes).get("document", {}))
	for path: String in images:  # pictures the panes show, from the sample folder
		var img := Image.load_from_file(dir.path_join(path))
		panes.put_image(path, ImageTexture.create_from_image(img) if img else null)
	InputMode.current = InputMode.Kind.TOUCH if Ui.is_compact(main.get_viewport()) else InputMode.Kind.MOUSE
	logic.handle({
		type = "logic", full = true, npcs = npcs, personal = personal, players = {logic.presence.your_id: me},
	})
	for i in 300:  # an NPC's portrait renders from its model
		if not logic.npcs.loading():
			break
		await f._frames(1)
	await f._frames(10)
	return main


## A plot of your field, bare, with seeds to plant.
func space_farm_plot() -> Node:
	var data := {title = "Plot 1 · field 3", next = false, later = false, next_n = 3, price = 150, can_buy = false,
		poor = false, plant = true, growing = false, ripe = false, no_seeds = false, crop = "Carrot", left = "",
		more_empty = true}
	for crop: String in ["carrot", "tomato", "pumpkin", "sunflower"]:
		var held: int = {carrot = 3, tomato = 1}.get(crop, 0)
		data[crop + "_held"] = held
		data[crop + "_has"] = held > 0
	return await _farm({plot = {visible = true, data = data}})


## A free field's sign, pressed by a farmer whose crops wait to come back
## (v0.3 device session 2: claimable fields).
func space_farm_field() -> Node:
	var data := {title = "Field 3", can_claim = true, crops = true, no_crops = false, mine = false, look = false,
		fields = 6, p0_has = true, p0_name = "Carrot", p0_ripe = true, p0_left = "",
		p1_has = true, p1_name = "Tomato", p1_ripe = false, p1_left = "6 min", p2_has = false, p3_has = false}
	return await _farm({field = {visible = true, data = data}})


## Mabel's dialogue, on the seeds page (v0.3.1: steppers, "Need 40 more",
## buttons pinned under the list).
func space_farm_mabel() -> Node:
	return await _mabel({seeds = true}, 20, 4)


## Mabel's sell page after selling everything (v0.3.1 board SellEmpty).
func space_farm_sell_empty() -> Node:
	return await _mabel({sell = true, sell_empty = true, sold = 12}, 32, 0)


func _mabel(view: Dictionary, coins: int, carrots: int) -> Node:
	var seeds := {carrot = 5, tomato = 12, pumpkin = 30, sunflower = 60}
	var data := {menu = false, seeds = false, sell = false, sell_list = false, sell_empty = false, total = 6 * carrots,
		sold = 0}
	data.merge(view, true)
	for crop: String in seeds:
		data[crop + "_seed"] = seeds[crop]
		data[crop + "_need"] = maxi(0, seeds[crop] - coins)
		data[crop + "_held"] = {carrot = 3, tomato = 1}.get(crop, 0)
		data[crop + "_basket"] = carrots if crop == "carrot" else 0
		data[crop + "_value"] = 6 * carrots if crop == "carrot" else 0
	return await _farm({mabel_chat = {visible = true, data = data}},
		{mabel = {visible = true, position = Vector3(5.25, 0, 8), yaw = 90.0, gesture = ""}}, coins)


## 0.4.0 M21-B: the Build Yard (samples/yard) with its own panes, HUD chips
## and blueprint pictures (blueprints/thumbs, which `build.py screens`
## generates first).
const YARD_BLUEPRINTS := ["crate", "mushroom", "tree", "duck", "boat", "rocket", "windmill", "house", "lighthouse",
	"robot", "balloon", "castle"]


func _yard(personal: Dictionary, me := {}) -> Node:
	var vars := {stars = 7.0, wins = 1.0, match = "", on_bp = false}
	vars.merge(me, true)
	var images := []
	for id: String in YARD_BLUEPRINTS:
		images.append("blueprints/thumbs/%s.png" % id)
	return await _sample(TestSamples.yard_dir(), personal, {}, vars, images)


## The blueprint picker with the Builder tier open and the Master one shut.
func space_yard_blueprints() -> Node:
	var data := {stars = 7, has_bench = true, no_bench = false, open1 = true, open2 = false, need1 = 6, need2 = 12}
	var got := [3, 2, 1, 0, 1]
	for i in YARD_BLUEPRINTS.size():
		data["s%d" % i] = ["☆☆☆", "★☆☆", "★★☆", "★★★"][got[i] if i < got.size() else 0]
	return await _yard({blueprints = {visible = true, data = data}})


## Your bench while copying a blueprint, past Done's line (its match chip on the HUD).
func space_yard_bench() -> Node:
	var data := {title = "Bench 3", can_claim = false, elsewhere = false, my_n = 3, mine = true, other = false,
		held = false, owner = "", on_bp = true, menu = false, on_free = false, idle = false, bp_name = "Duck", match = "93%",
		match_n = 0.93, can_done = true, elapsed = "1 min 48 s", par = "2 min 30 s", has_free = true, moderate = false}
	return await _yard({bench = {visible = true, data = data}}, {match = "93%", on_bp = true})


## A blueprint finished in full within par, with the next one open.
func space_yard_finished() -> Node:
	var data := {title = "Duck", stars = "★★★", time = "1 min 52 s", par = "2 min 30 s", best = "1 min 52 s",
		has_best = true, new_best = true, perfect = true, full = false, close = false, next = "Boat", next_open = true,
		total = 10}
	return await _yard({finished = {visible = true, data = data}}, {stars = 10.0})


## Rating an entry of the theme of the day at its plinth (0.4.0 M25.1).
func space_yard_rate() -> Node:
	var data := {name = "Ada", theme = "A cosy cottage", own = false, rate = true, mine = 4}
	return await _yard({rate = {visible = true, data = data}})


## Rating the second build of a build-off.
func space_yard_vote() -> Node:
	var data := {title = "Build 2 of 5", own = false, rate = true, mine = 4, theme = "Something that flies"}
	return await _yard({vote = {visible = true, data = data}})
