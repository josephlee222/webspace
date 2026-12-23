class_name PeopleTeams
extends RefCounted
## Which team everyone in the room is on, as the space's game says
## (logic.json's `game` and each player's variables): RoomPeople gives name tags
## the team's mark and name, and puts its ring under their feet and yours.
## Someone who sits a round out keeps the tag and loses the ring.

## Someone's team changed.
signal changed

## id -> {team: int (from 1), name: String, colour: Color, plays: bool}; people
## without a team are not in it.
var of := {}
## SpaceLogic, or a stand-in with def, vars and players.
var logic: Object


func attach(l: SpaceLogic) -> void:
	logic = l
	l.changed.connect(refresh)
	l.panes_changed.connect(func(_names: PackedStringArray) -> void: refresh())


## Reads the room's variables again.
func refresh() -> void:
	var was := of
	of = {}
	var def := logic.get(&"def") as LogicDef if logic else null
	if def and not def.game.is_empty() and def.game.team != "":
		var teams: Array = def.game.teams
		var rounds: bool = not def.game.round.is_empty()
		var playing: bool = rounds and logic.vars.get("game_phase") == "playing"
		for id: int in logic.players:
			var mine: Dictionary = logic.players[id]
			var n := int(mine.get(def.game.team, 0))
			if n >= 1 and n <= teams.size():
				of[id] = {team = n, name = teams[n - 1].name, colour = teams[n - 1].colour,
					plays = not playing or int(mine.get("game_side", 0)) != 0}
	if of != was:
		changed.emit()


## Puts person `id`'s ring under `body`, or takes it away.
func ring(id: int, body: Node3D) -> void:
	var t: Dictionary = of.get(id, {})
	var r := body.get_node_or_null(^"TeamRing") as TeamRing
	if t.is_empty() or not t.plays:
		if r:
			r.visible = false
		return
	if r == null:
		r = TeamRing.new()
		body.add_child(r)
	r.visible = true
	r.show_team(t.team, t.colour)
