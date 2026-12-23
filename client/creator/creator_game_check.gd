class_name CreatorGameCheck
extends RefCounted
## What a game still needs (docs/game-rules.md), in the creator's words:
## problems() is what wsd would refuse, for the Checks sheet and the rule
## cards; next_step() is the one thing to do next, for the pill under the
## world ("Put down a start for Red"), until the game is ready to play.

const T := CreatorLines.Part.THEN


## Everything that stops a build: [{rule: its number from 0 or -1, text}].
static func problems(game: CreatorGame) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not game.is_on():
		return out
	var names := {}
	for t: Dictionary in game.pieces.teams():
		var name := String(t.get("name", "")).strip_edges().to_lower()
		if name == "":
			out.append({rule = -1, text = translate("A team has no name.")})
		elif names.has(name):
			out.append({rule = -1, text = translate("Two teams are called %s.") % t.name})
		names[name] = true
	for c: Dictionary in game.counters():
		if String(c.get("title", c.name)).strip_edges() == "":
			out.append({rule = -1, text = translate("A counter has no name.")})
	for i in game.rules().size():
		var why := rule_problem(game, i)
		if why != "":
			out.append({rule = i, text = why})
	return out


## What is wrong with rule `i`, or "".
static func rule_problem(game: CreatorGame, i: int) -> String:
	var r: Dictionary = game.rules()[i]
	var why := game.lines.check(CreatorLines.Part.WHEN, r.get("when"), {player = false, team = false})
	if why != "":
		return sentence(why)
	var wrong := game.lines.check_lines(r.get("if", []), r.get("then", []), game.roles(r))
	if not wrong.is_empty():
		return sentence(wrong.text)
	if (r.get("then", []) as Array).is_empty():
		return translate("Say what happens.")
	return ""


static func sentence(s: String) -> String:
	return s.left(1).to_upper() + s.substr(1)


## The next thing the game needs: {text, action: the button's words, kind: a
## piece to put down ("" for none), settings, rule: a rule to open or -1};
## `ready` true when it can be played.
static func next_step(game: CreatorGame) -> Dictionary:
	var pieces := game.pieces
	var missing := _missing_start(pieces)
	if missing != "":
		return _place(translate("Put down a start for %s.") % pieces.team_name(missing), "team_start", {"team": missing})
	for i in game.rules().size():
		for l in pieces.rule_lines(game.rules()[i]):
			for f: Dictionary in l.def.get("fields", []):
				if f.type != "piece" or f.get("optional", false) or String(l.line.get(f.name, "")) != "":
					continue
				var kind := kind_for(pieces.lib, f)
				if kind == "" or not game.lines.options(f).is_empty():
					continue
				return _place(translate("Rule %d needs a %s.") % [i + 1, translate(pieces.lib.template(kind).title).to_lower()], kind)
	if not _uses(game, "start_round") and game.value("round.start") == "button":
		return _place(translate("Rounds wait for a button: put one down."), "button",
			{"prompt": translate("Start the round"), "press": [{"do": "start_round"}]})
	var by := String(game.value("win.by"))
	if by == "last":
		if not _uses(game, "lives") and not _has(pieces, "hazard", "does", "take a life"):
			return _place(translate("Nothing takes a life yet: put down some lava."), "hazard", {"does": "take a life"})
	elif not _uses(game, "points") and not _has(pieces, "pickup", "gives", "points") and not _uses(game, "end_round"):
		return _place(translate("Nothing gives points yet: put down some coins."), "pickup", {})
	var wrong := problems(game)
	if not wrong.is_empty():
		var rule: int = wrong[0].rule
		return {ready = false, text = translate("Rule %d: %s") % [rule + 1, wrong[0].text] if rule >= 0 else wrong[0].text,
			action = translate("Open") , kind = "", settings = {}, rule = rule}
	return {ready = true, text = translate("Everything is in place. Ready to play."), action = translate("Try a round"),
		kind = "", settings = {}, rule = -1}


static func _place(text: String, kind: String, settings := {}) -> Dictionary:
	return {ready = false, text = text, action = translate("Put it down"), kind = kind, settings = settings, rule = -1}


## The first team without a start of its own or one for any team, "" when
## each has one or there are no teams (the spawn point does then).
static func _missing_start(pieces: CreatorPieces) -> String:
	var have := {}
	for it in pieces.items():
		if it.kind == "team_start":
			have[String(pieces.settings(it.name).team)] = true
	if have.has("any"):
		return ""
	for i in pieces.teams().size():
		if not have.has("team%d" % (i + 1)):
			return "team%d" % (i + 1)
	return ""


## The kind of piece to offer for a piece field: a zone to walk into, a
## pick-up to touch, a button to press, a door to open.
static func kind_for(lib: CreatorLibrary, f: Dictionary) -> String:
	match String(f.get("event", "")):
		"enter", "leave":
			return "zone"
		"touch":
			return "pickup"
	for kind: String in lib.templates:
		if f.has("event") and (lib.template(kind).get("events", {}) as Dictionary).has(f.event):
			return kind
		if f.has("answers") and f.answers in lib.answers(kind):
			return kind
	return ""


## Whether any rule, button or pad has a Then line of `kind`.
static func _uses(game: CreatorGame, kind: String) -> bool:
	for r: Dictionary in game.rules():
		if (r.get("then", []) as Array).any(func(l: Variant) -> bool: return CreatorLines.kind_of(T, l) == kind):
			return true
	for it in game.pieces.items():
		var s := game.pieces.settings(it.name)
		for p: Dictionary in game.pieces.lib.params(it.kind):
			if p.type == "steps" and CreatorLibrary.then_lines(s.get(p.name)).any(
					func(l: Variant) -> bool: return CreatorLines.kind_of(T, l) == kind):
				return true
	return false


static func _has(pieces: CreatorPieces, kind: String, key: String, v: String) -> bool:
	return pieces.items().any(func(it: Dictionary) -> bool:
		return it.kind == kind and pieces.settings(it.name).get(key) == v)


## tr() for static functions (the string lint and messages.pot see it).
static func translate(s: String) -> String:
	return TranslationServer.translate(s)
