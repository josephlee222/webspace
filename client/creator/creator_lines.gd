class_name CreatorLines
extends RefCounted
## When, If and Then lines (docs/game-rules.md) as the editor handles them:
## which lines fit where one stands, a new line with its fields filled in as
## far as they can be, what wsd would refuse, worded for the creator, and each
## line as a sentence ("Give them 2 points"). Buttons, pads and game rules all
## use it; the lines themselves are data (CreatorLibrary's steps, ifs, whens).
##
## `roles` say who a line can be for where it stands: {player: somebody did
## it, team: a team is known, found: an If line found that team}. Without teams
## every player is a side of their own, so "team" is then one player.

enum Part { WHEN, IF, THEN }
## The field that names a line's kind, per part.
const KEYS: Array[String] = ["on", "is", "do"]
## A field value that is only a gap in a sentence so far.
const BLANK := "…"

var pieces: CreatorPieces
var lib: CreatorLibrary


func _init(p: CreatorPieces) -> void:
	pieces = p
	lib = p.lib


func defs(part: Part) -> Dictionary:
	return [lib.whens, lib.ifs, lib.steps][part]


static func kind_of(part: Part, line: Variant) -> String:
	return String(line.get(KEYS[part], "")) if line is Dictionary else ""


## The definition of a line, {} for one this app doesn't know.
func def_of(part: Part, line: Variant) -> Dictionary:
	return defs(part).get(kind_of(part, line), {})


# --- who a line can be for ----------------------------------------------------

## The roles in a game rule's If lines: what its When line gives.
func rule_roles(when: Variant) -> Dictionary:
	var def := def_of(Part.WHEN, when)
	var player := bool(def.get("player", false))
	return {player = player, team = player or bool(def.get("side", false)), found = bool(def.get("side", false))}


## The roles of a "steps" setting's lines (the param says "player").
static func event_roles(param: Dictionary) -> Dictionary:
	var player := bool(param.get("player", false))
	return {player = player, team = player, found = false}


## `roles` once `ifs` hold: one that looks for the only team in a zone has
## found a team.
func with_ifs(roles: Dictionary, ifs: Array) -> Dictionary:
	for line: Variant in ifs:
		if def_of(Part.IF, line).has("side"):
			return roles.merged({team = true, found = true}, true)
	return roles


## Whether a who field may say `who` under `roles` ("team1" and so on: by
## the game's teams).
func who_fits(who: String, roles: Dictionary) -> bool:
	match who:
		"player":
			return roles.player
		"team":
			return roles.team and pieces.has_game()
	return true


# --- which lines there are ----------------------------------------------------

## Whether lines of kind `def` make sense where `roles` stand at all: a
## visitor for those that need one, a game, teams, lives.
func fits(def: Dictionary, part: Part, roles: Dictionary) -> bool:
	return _misfit(def, part, roles) == ""


## The kinds a line may be, in the library's order.
func offered(part: Part, roles: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for kind: String in defs(part):
		if part == Part.THEN and pieces.has_game() and roles.get("rule", false) and kind in ["start_timer", "stop_timer", "emit"]:
			continue  # a button's own timer; rules have "every"
		if fits(defs(part)[kind], part, roles):
			out.append(kind)
	return out


## A new line of `kind` with its fields' defaults: one that can't be for
## "player" is for whoever there is, and a field with a single thing to pick
## names it. An optional field is left out until it is picked.
func new_line(part: Part, kind: String, roles: Dictionary) -> Dictionary:
	var line := {KEYS[part]: kind}
	for f: Dictionary in (defs(part).get(kind, {}) as Dictionary).get("fields", []):
		if f.get("optional", false):
			continue
		var v: Variant = f.get("default")
		match String(f.type):
			"int":
				v = int(v)
			"who":
				v = _best_who(f, roles)
			"piece", "counter", "spawn":
				var names := options(f)
				if String(v) == "" and names.size() == 1:
					v = names[0]
		line[String(f.name)] = v
	return line


## What a piece, counter or spawn field may name.
func options(f: Dictionary) -> Array[String]:
	match String(f.type):
		"piece":
			return pieces.pieces_for(f.get("kinds", []), String(f.get("answers", "")), String(f.get("event", "")))
		"counter":
			return pieces.counters()
		"spawn":
			var out: Array[String] = []
			for s in pieces.spawn_points():
				out.append(s.name)
			return out
	return []


## Makes `lines` fit `roles` after the When or If lines changed: a line for
## "player" where nobody did anything is then for whoever there is.
func settle(part: Part, lines: Array, roles: Dictionary) -> void:
	for line: Variant in lines:
		for f: Dictionary in def_of(part, line).get("fields", []):
			if f.type == "who" and line.has(f.name) and not who_fits(String(line[f.name]), roles):
				line[f.name] = _best_who(f, roles)


func _best_who(f: Dictionary, roles: Dictionary) -> String:
	var choices: Array = f.get("choices", [])
	var def := String(f.get("default", ""))
	if roles.get("found", false) and "team" in choices and def == "player":
		return "team"  # "Only one team is in the zone": that team is meant
	if who_fits(def, roles):
		return def
	for who: String in ["team", "everyone", "score"]:
		if who in choices and who_fits(who, roles):
			return who
	return "team1" if "teams" in choices else def


# --- what is wrong ------------------------------------------------------------

## Why wsd would refuse this line, or "".
func check(part: Part, line: Variant, roles: Dictionary) -> String:
	var def := def_of(part, line)
	if def.is_empty():
		return translate("this app doesn't know this line. Update the app to change it.")
	var why := _misfit(def, part, roles)
	if why != "":
		return why
	for f: Dictionary in def.get("fields", []):
		if not (line as Dictionary).has(f.name):
			if f.get("optional", false):
				continue
			return pieces.check_value(f, f.get("default", ""), roles)
		why = pieces.check_value(f, line[f.name], roles)
		if why != "":
			return why
	return ""


## The first problem in If and Then lines: {part, index, text}, or {}.
func check_lines(ifs: Array, then: Array, roles: Dictionary) -> Dictionary:
	roles = with_ifs(roles, ifs)
	for part: Part in [Part.IF, Part.THEN]:
		var lines: Array = ifs if part == Part.IF else then
		for i in lines.size():
			var why := check(part, lines[i], roles)
			if why != "":
				return {part = part, index = i, text = why}
	return {}


func _misfit(def: Dictionary, part: Part, roles: Dictionary) -> String:
	if def.get("game", false) and not pieces.has_game():
		return translate("this needs a game. Turn one on with the Game tool.")
	if def.get("teams", false) and pieces.teams().is_empty():
		return translate("this needs teams. Set how many under Game, Setup.")
	if def.get("lives", false) and pieces.lives() == 0:
		return translate("this needs lives. Set how many under Game, Setup.")
	if part != Part.WHEN and def.get("player", false) and not roles.player:
		return translate("nobody did anything here, so there is no one it can be for.")
	return ""


# --- as sentences ---------------------------------------------------------------

## `line` as a sentence, "Give them 2 points"; a gap (BLANK) stands for what
## is not picked yet.
func text(part: Part, line: Variant, roles: Dictionary) -> String:
	var def := def_of(part, line)
	if def.is_empty():
		return kind_of(part, line)
	var says := translate(_template(def, line))
	if part == Part.IF and line.get("not", false):
		says = translate(def.says_not) if def.has("says_not") else translate("Not: %s") % says
	for f: Dictionary in def.get("fields", []):
		var v: Variant = line.get(f.name, f.get("default", ""))
		if f.type == "who":
			for form: String in ["them", "their", ""]:
				var gap: String = "{%s:%s}" % [f.name, form] if form != "" else "{%s}" % f.name
				says = says.replace(gap, _who(String(v), form, roles))
		else:
			says = says.replace("{%s}" % f.name, _shown(f, v))
	return says.left(1).to_upper() + says.substr(1)


## The sentence of `def` that goes with the line's values: the first whose
## "with" holds ("*" something picked, "<0" below zero, else that value).
func _template(def: Dictionary, line: Dictionary) -> String:
	var says: Variant = def.get("says", def.get("title", ""))
	if says is String:
		return says
	for one: Dictionary in says:
		var ok := true
		var want: Dictionary = one.get("with", {})
		for name: String in want:
			var v: Variant = pieces.teams().size() if name == "teams" else line.get(name, "")
			match String(want[name]):
				"*":
					ok = ok and (v != "" if v is String else float(v) > 0.0)
				"<0":
					ok = ok and float(v) < 0.0
				_:
					ok = ok and str(v) == want[name]
		if ok:
			return one.says
	return String(def.get("title", ""))


func _shown(f: Dictionary, v: Variant) -> String:
	match String(f.type):
		"int", "number":
			var n := absf(float(v)) if f.has("unit") else float(v)
			var num := Text.number(n, 1)
			if not f.has("unit"):
				return num
			var unit := TranslationServer.translate_plural(f.unit.one, f.unit.other, 1 if n == 1.0 else 2)
			return unit.replace("%d", num).replace("%s", num)
		"piece", "spawn":
			return pieces.label(String(v)) if String(v) != "" else BLANK
		"team":
			return pieces.team_name(String(v))
		"counter":
			return pieces.counter_title(String(v)) if String(v) != "" else BLANK
		"sound", "choice":
			return translate(String(v).capitalize()).to_lower()
	return String(v) if String(v) != "" else BLANK


## Whom a line is for, inside a sentence. `form`: "" they ("their team
## wins"), "them" (give them), "their" (their score).
func _who(who: String, form: String, roles: Dictionary) -> String:
	var teams := not pieces.teams().is_empty()
	match who:
		"player":
			return {"": translate("they"), "them": translate("them"), "their": translate("their")}[form]
		"team":
			var name := translate("their team")
			if roles.get("found", false):
				name = translate("that team") if teams else translate("that player")
			elif not teams:
				return _who("player", form, roles)
			return translate("%s's") % name if form == "their" else name
		"everyone":
			return translate("everyone's") if form == "their" else translate("everyone")
		"nobody":
			return translate("nobody")
	var team := pieces.team_name(who)
	return translate("%s's") % team if form == "their" else team


## Names a who choice for a picker: "Whoever did it", "That team", "Red".
func who_title(who: String, roles: Dictionary) -> String:
	match who:
		"player":
			return translate("Whoever did it")
		"team":
			if pieces.teams().is_empty():
				return translate("That player") if roles.get("found", false) else translate("Whoever did it")
			return translate("That team") if roles.get("found", false) else translate("Their team")
		"everyone":
			return translate("Everyone")
		"score":
			return translate("Whoever has the most points")
		"nobody":
			return translate("Nobody")
	return pieces.team_name(who)


## tr() for text built here (the string lint and messages.pot see it).
static func translate(s: String) -> String:
	return TranslationServer.translate(s)
