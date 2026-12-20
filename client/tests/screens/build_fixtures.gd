class_name BuildFixtures
extends RefCounted
## Screen catalog states for building (0.4.0 M20-D): the build view on a
## phone held sideways and upright and on desktop, over a bench canvas,
## with the HUD's match and timer chips; and a pane with a star rating.
## ScreenFixtures.STATES lists them; ScreenFixtures.build calls here for a
## builder neither it nor GameFixtures has.

const LOGIC := {
	"format": "webspace-logic/1",
	"palettes": {"blocks": ["#ecece4", "#d6403a", "#3c404a", "#ffd65a", "#8c8c96", "#785234", "#4ca046",
		"#346e36", "#5a96dc", "#f0963c", "#aa7850", "#c83c78", "#6ec8e6", "#1e222c"]},
	"canvases": {"bench": {"at": [-2, 0, -4], "size": [16, 16, 16], "voxel": 0.25, "palette": "blocks",
		"prompt": "Build", "range": 4}},
	"panes": {"vote": {"document": "panes/vote.json"}},
	"hud": [
		{"icon": "star", "label": "stars", "value": "me.stars"},
		{"icon": "target", "label": "match", "value": "me.match", "if": "me.building"},
		{"icon": "timer", "label": "left", "timer": "round", "if": "me.building"},
	],
}
const VOTE_PANE := {
	"format": "webspace-pane/1", "title": "Rate this build",
	"blocks": [
		{"heading": "{{data.builder}}'s {{data.theme}}"},
		{"text": "Tap the stars to rate it. Your vote stays secret until the results."},
		{"rating": "vote", "of": 5, "selected": "me.my_vote", "align": "center"},
		{"text": "Build {{data.at}} of {{data.of}}", "style": "plain", "align": "center"},
	],
}
## Seconds left on the round, held for every run.
const NOW_MS := 1_000

var f: ScreenFixtures


func _init(fixtures: ScreenFixtures) -> void:
	f = fixtures


## The build view over the bench, Place and colour 2 picked.
func space_build() -> Node:
	var main := await _logic_space()
	var logic: SpaceLogic = main.effects.logic
	var cells := PackedByteArray()
	cells.resize(16 * 16 * 16)
	logic.handle({type = "logic", full = true,
		players = {logic.presence.your_id: {stars = 14.0, match = "72%", building = true}},
		timers = {round = {running = true, end_ms = NOW_MS + 192_000}},
		canvases = {bench = {rev = 1, size = Vector3i(16, 16, 16), cells = cells, can_build = true,
			label = "Lighthouse"}}})
	logic.canvases.open_build.call("bench")
	(Router.model(AppBuild.ROUTE) as BuildModel).set_colour(2)
	await f._frames(10)
	return main


## A pane sheet with a star rating, three stars picked.
func space_pane_rating() -> Node:
	var main := await _logic_space()
	var logic: SpaceLogic = main.effects.logic
	var panes: SpacePanes = main.effects.panes
	panes.put_document("vote", SpacePanes.parse_document(JSON.stringify(VOTE_PANE).to_utf8_buffer()).get("document", {}))
	logic.handle({type = "logic", full = true, players = {logic.presence.your_id: {stars = 14.0, my_vote = 3.0}},
		panes = {vote = {visible = true, data = {builder = "Ada", theme = "lighthouse", at = 2, of = 5}}}})
	(main.hud_controller.panes as AppPanes).open("vote")
	await f._frames(10)
	return main


func _logic_space() -> Node:
	var main := await f._space()
	var logic: SpaceLogic = main.effects.logic
	logic.presence.state = "joined"  # held: no room runs in the catalog
	logic.use(LogicDef.parse(JSON.stringify(LOGIC)))
	(main.hud_controller.logic.stats as HudStats).model.clock = func() -> int: return NOW_MS
	InputMode.current = InputMode.Kind.TOUCH if Ui.is_compact(main.get_viewport()) else InputMode.Kind.MOUSE
	return main
