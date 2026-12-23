class_name TeamMark
extends RefCounted
## A team's mark: a filled shape that goes with its colour everywhere a team
## shows (the score bar, name tags, the ring under someone's feet), so nobody
## has to tell red from green. Team 1 is a circle, then a square, a triangle and
## a diamond.
##
##     chip.icon_name = TeamMark.icon(2)
##     chip.icon_colour = TeamMark.over_world(colour)

const ICONS: Array[StringName] = [&"team-circle", &"team-square", &"team-triangle", &"team-diamond"]
## Corners of the round one's outline.
const ROUND := 40


## The icon of team `team` (from 1).
static func icon(team: int) -> StringName:
	return ICONS[posmod(team - 1, ICONS.size())]


## `colour` made light enough to read on the dark scrims and cards over the 3D
## world (any theme: the world behind them is the same).
static func over_world(colour: Color) -> Color:
	return UiTokens.readable(colour, Ui.color(&"overlay"), Ui.color(&"world_text"))


## Team `team`'s shape as corners around the origin, its front towards -y, each
## side `inside` away. Drawn at two sizes it makes a band as wide all round,
## since every side is as far from the middle.
static func outline(team: int, inside: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	match icon(team):
		&"team-circle":
			for i in ROUND:
				out.append(Vector2.UP.rotated(TAU * i / ROUND) * inside)
		&"team-square":
			out = [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
			for i in 4:
				out[i] *= inside
		&"team-triangle":
			for i in 3:
				out.append(Vector2.UP.rotated(TAU * i / 3.0) * inside * 2.0)
		&"team-diamond":
			var long := 1.55  # against the short half: longer than a square on its corner
			var k := inside * sqrt(1.0 + long * long) / long
			out = [Vector2(0, -k * long), Vector2(k, 0), Vector2(0, k * long), Vector2(-k, 0)]
	return out
