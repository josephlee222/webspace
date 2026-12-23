extends GutTest
## Teams in the world: name tags say the team with its mark and name, a ring in
## the team's shape lies under everyone who plays, and colours stay readable on
## the dark cards.

const COLOURS: Array[Color] = [Color("#e5484d"), Color("#3e7bfa"), Color("#1d2b4f"), Color("#f5a524")]


func test_each_team_has_its_own_shape() -> void:
	var seen := {}
	for team in range(1, Contract.MAX_GAME_TEAMS + 1):
		assert_true(UiIcons.has(TeamMark.icon(team)))
		seen[TeamMark.icon(team)] = true
		# Two sizes of the outline make a band as wide all round.
		var out := TeamMark.outline(team, 1.0)
		for i in out.size():
			var a := out[i]
			var b := out[(i + 1) % out.size()]
			var off := absf(a.cross(b)) / a.distance_to(b)
			assert_almost_eq(off, 1.0, 0.01, "%s side %d" % [TeamMark.icon(team), i])
	assert_eq(seen.size(), Contract.MAX_GAME_TEAMS, "no two alike")


func test_colours_read_on_the_dark_cards() -> void:
	for c in COLOURS:
		assert_gte(UiTokens.contrast(TeamMark.over_world(c), Ui.color(&"overlay")), UiTokens.MIN_TEXT_CONTRAST)


func test_tags_and_rings_follow_the_room() -> void:
	var r := _room()
	var logic: SpaceLogic = r.logic
	var people: RoomPeople = r.people
	people.roles = {"k2": "owner"}
	var bo: RemoteAvatar = people._spawn(2)
	people._changed()
	assert_eq(bo.role_tag.text, "Owner")
	logic.handle({type = "logic", full = true, vars = {game_phase = "playing"},
		players = {1: {game_team = 1, game_side = 1}, 2: {game_team = 2, game_side = 2}}})
	assert_eq(bo.role_tag.text, "Blue · Owner")
	assert_true(bo.role_tag.visible)
	assert_not_null(bo.tags.icon, "the mark before the line")
	assert_true((bo.get_node(^"TeamRing") as TeamRing).visible)
	assert_true((people.you.get_node(^"TeamRing") as TeamRing).visible, "yours too")
	assert_ne((bo.get_node(^"TeamRing") as TeamRing).mesh, (people.you.get_node(^"TeamRing") as TeamRing).mesh)
	var cy: RemoteAvatar = people._spawn(3)
	assert_null(cy.get_node_or_null(^"TeamRing"), "on no team")
	assert_false(cy.role_tag.visible)
	# Out of the round: the ring goes, the tag stays.
	logic.handle({type = "logic", players = {2: {game_side = 0}}})
	assert_false((bo.get_node(^"TeamRing") as TeamRing).visible)
	assert_eq(bo.role_tag.text, "Blue · Owner")
	# Another space without a game.
	logic.clear()
	assert_eq(bo.role_tag.text, "Owner")
	assert_null(bo.tags.icon)
	assert_false((people.you.get_node(^"TeamRing") as TeamRing).visible)


func test_the_ring_lies_on_the_ground() -> void:
	var flat := TeamRing.lying(2.0, 2.0, Vector3.UP, Vector3(1, 0, 0))
	assert_almost_eq(flat.origin, Vector3(0, TeamRing.OVER_M, 0), Vector3.ONE * 1e-4)
	assert_almost_eq(-flat.basis.z, Vector3(1, 0, 0), Vector3.ONE * 1e-4, "its front where they face")
	var jump := TeamRing.lying(3.0, 2.0, Vector3.UP, Vector3.FORWARD)
	assert_almost_eq(jump.origin.y, -1.0 + TeamRing.OVER_M, 1e-4, "it stays down")
	assert_lt(jump.basis.x.length(), 1.0, "and shrinks")
	var slope := Vector3(0, 1, 1).normalized()
	assert_almost_eq(TeamRing.lying(0.0, 0.0, slope, Vector3.FORWARD).basis.y.normalized(), slope, Vector3.ONE * 1e-4)
	assert_almost_eq(TeamRing.lying(5.0, NAN, Vector3.UP, Vector3.FORWARD).origin.y, TeamRing.OVER_M, 1e-4, "over a hole")


func _room() -> Dictionary:
	var logic := SpaceLogic.new()
	add_child_autofree(logic)
	var presence := PresenceSync.new()
	add_child_autofree(presence)
	presence.state = "joined"
	logic.presence = presence
	var people := presence.people
	people.teams.attach(logic)
	people.you = AvatarController.new()
	add_child_autofree(people.you)
	people.welcome(1, [{id = 1, name = "Ada", key = "k1", avatar_url = ""}, {id = 2, name = "Bo", key = "k2", avatar_url = ""},
		{id = 3, name = "Cy", key = "k3", avatar_url = ""}])
	logic.use(LogicDef.parse(JSON.stringify({format = "webspace-logic/1", game = {team = "game_team",
		teams = [{name = "Red", color = "#e5484d"}, {name = "Blue", color = "#3e7bfa"}], round = {win = "most", players = 2}}})))
	return {logic = logic, people = people}
