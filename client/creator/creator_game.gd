class_name CreatorGame
extends RefCounted
## The game of the space being edited (docs/game-rules.md): turns it on from a
## ready-made start or from nothing and off again, and changes its set-up,
## teams, counters and When/If/Then rules in voxspace.json's "game". Every
## change is one step in the editor's undo (quick repeats of the same one
## merge). Values that are the default are left out of the file.
##
## CreatorTools owns it and listens to `edited` to save and recheck.

signal edited

## The voxspace.json version a game needs, and the one before it.
const VERSION := 10
const PLAIN_VERSION := 9
const TEAMS: Array[Dictionary] = [{"name": "Red", "colour": "#e5484d"}, {"name": "Blue", "colour": "#3e7bfa"},
	{"name": "Green", "colour": "#30a46c"}, {"name": "Yellow", "colour": "#f5a524"}]
const TARGET := 10
## What a setting is when the file doesn't say ("round.players" and "lives"
## depend on the teams and on who wins: value()).
const DEFAULTS := {"title": "", "round.seconds": 180, "round.start": "auto", "round.wait": 10, "win.by": "most",
	"keep_wins": false}
## Ready-made starts: what the Game tool offers before there is a game.
const STARTS: Array[Dictionary] = [
	{id = &"zone", title = "Hold the zone", icon = &"flag", summary = "Two teams. A point for every second only one of them is in the zone."},
	{id = &"coins", title = "Coin rush", icon = &"coins", summary = "Everyone for themselves. Most coins when the time is up wins."},
	{id = &"last", title = "Last one standing", icon = &"heart", summary = "Three lives each. Stay off the lava longer than everyone else."},
	{id = &"empty", title = "Start from nothing", icon = &"plus", summary = "Rounds and a clock. The rules are up to you."},
]

var pieces: CreatorPieces
var history: CreatorHistory
var lines: CreatorLines


func reset(p: CreatorPieces, h: CreatorHistory) -> void:
	pieces = p
	history = h
	lines = CreatorLines.new(p) if p else null


func is_on() -> bool:
	return pieces != null and pieces.has_game()


func _game() -> Dictionary:
	return pieces.doc.game


# --- on and off -----------------------------------------------------------------

## Turns a game on from one of STARTS.
func start(id: StringName) -> void:
	if pieces == null or is_on():
		return
	history.before_pieces()
	var g := {}
	match id:
		&"zone":
			g = {"title": tr("Hold the zone"), "teams": [_team(0), _team(1)], "rules": [
				_opening(tr("Get to the zone!")),
				{"when": {"on": "every", "seconds": 1}, "if": [{"is": "only_in", "zone": ""}],
					"then": [{"do": "points", "who": "team", "by": 1}]}]}
		&"coins":
			g = {"title": tr("Coin rush"), "round": {"seconds": 120}, "rules": [_opening(tr("Grab the coins!"))]}
		&"last":
			g = {"title": tr("Last one standing"), "round": {"players": 2}, "win": {"by": "last"},
				"rules": [_opening(tr("Stay off the lava!"))]}
		_:
			g = {"title": tr("My game")}
	pieces.doc["game"] = g
	pieces.doc["version"] = maxi(int(pieces.doc.get("version", PLAIN_VERSION)), VERSION)
	for p in pieces.pieces():
		if p is Dictionary:
			placed(String(p.get("name", "")))
	edited.emit()


func _opening(text: String) -> Dictionary:
	return {"when": {"on": "round_start"}, "then": [{"do": "toast", "text": text}]}


## Turns the game off: its rules and set-up go, its pieces stay.
func stop() -> void:
	if not is_on():
		return
	history.before_pieces()
	pieces.doc.erase("game")
	if int(pieces.doc.get("version", 0)) == VERSION and not _needs_version(pieces.doc):
		pieces.doc["version"] = PLAIN_VERSION
	edited.emit()


## Whether hand-written parts of the source need VERSION by themselves.
static func _needs_version(doc: Dictionary) -> bool:
	for part: String in ["zones", "sets"]:
		var list: Variant = doc.get(part)
		if list is Array and (list as Array).any(func(e: Variant) -> bool:
				return e is Dictionary and (e.has("round") or e.has("touch") or e.has("spin"))):
			return true
	return false


# --- set-up ---------------------------------------------------------------------

## A setting ("round.seconds"), or what it is when the file doesn't say.
func value(key: String) -> Variant:
	var g := pieces.game()
	var at: Dictionary = g.get(key.get_slice(".", 0), {}) if key.contains(".") else g
	var name := key.get_slice(".", 1) if key.contains(".") else key
	return at.get(name, default_of(key))


func default_of(key: String) -> Variant:
	match key:
		"round.players":
			return maxi(pieces.teams().size(), 1)
		"lives":
			return 3 if value("win.by") == "last" else 0
		"win.target":
			return TARGET
	return DEFAULTS.get(key)


func set_value(key: String, v: Variant) -> void:
	if not is_on() or v == value(key):
		return
	history.before_pieces("game." + key)
	_put(key, v)
	if key == "win.by":
		# A target belongs to "first" and "together", and to no other.
		var win: Dictionary = _game().get("win", {})
		win.erase("target")
		if needs_target(String(v)):
			win["target"] = TARGET
		if v == "last" and pieces.lives() == 0:
			_game().erase("lives")
	edited.emit()


static func needs_target(win: String) -> bool:
	return win in ["first", "together"]


func _put(key: String, v: Variant) -> void:
	var g := _game()
	var section := key.get_slice(".", 0) if key.contains(".") else ""
	var name := key.get_slice(".", 1) if section != "" else key
	var at: Dictionary = g.get(section, {}) if section != "" else g
	if v == default_of(key) and key != "win.target":
		at.erase(name)
	else:
		at[name] = v
	if section != "":
		if at.is_empty():
			g.erase(section)
		else:
			g[section] = at


# --- teams ----------------------------------------------------------------------

func _team(i: int) -> Dictionary:
	return {"name": tr(TEAMS[i].name), "colour": TEAMS[i].colour}


## 0, or 2 to Contract.MAX_GAME_TEAMS teams. New ones take a name and a
## colour no other has.
func set_team_count(n: int) -> void:
	if not is_on() or n == 1 or n == pieces.teams().size():
		return
	history.before_pieces("game.teams")
	var teams: Array = pieces.teams().duplicate(true).slice(0, n)
	for i in TEAMS.size() * 2:
		if teams.size() >= n:
			break
		var t := _team(i % TEAMS.size())
		if not teams.any(func(o: Dictionary) -> bool: return o.name == t.name or o.colour == t.colour):
			teams.append(t)
	while teams.size() < n:
		teams.append({"name": tr("Team %d") % (teams.size() + 1), "colour": TEAMS[teams.size()].colour})
	if teams.is_empty():
		_game().erase("teams")
	else:
		_game()["teams"] = teams
	edited.emit()


## Changes a team's "name" or "colour".
func set_team(i: int, key: String, v: String) -> void:
	if i < 0 or i >= pieces.teams().size() or pieces.teams()[i].get(key) == v:
		return
	history.before_pieces("game.team%d.%s" % [i, key])
	pieces.teams()[i][key] = v
	edited.emit()


# --- counters -------------------------------------------------------------------

func counters() -> Array:
	return pieces.game().get("counters", [])


func add_counter() -> void:
	if not is_on() or counters().size() >= Contract.MAX_GAME_COUNTERS:
		return
	history.before_pieces()
	var n := 1
	while "counter_%d" % n in pieces.counters():
		n += 1
	var c := {"name": "counter_%d" % n, "title": tr("Counter %d") % n}
	if counters().filter(func(o: Dictionary) -> bool: return o.get("show", true)).size() >= Contract.MAX_HUD:
		c["show"] = false
	_game().get_or_add("counters", []).append(c)
	edited.emit()


## Changes a counter's title, icon, each, start or show; its name, which
## rules use, stays.
func set_counter(i: int, key: String, v: Variant) -> void:
	if i < 0 or i >= counters().size():
		return
	history.before_pieces("game.counter%d.%s" % [i, key])
	if v == {"icon": "star", "each": false, "start": 0, "show": true}.get(key):
		counters()[i].erase(key)
	else:
		counters()[i][key] = v
	edited.emit()


func remove_counter(i: int) -> void:
	if i < 0 or i >= counters().size():
		return
	history.before_pieces()
	counters().remove_at(i)
	if counters().is_empty():
		_game().erase("counters")
	edited.emit()


# --- rules ----------------------------------------------------------------------

func rules() -> Array:
	return pieces.game().get("rules", []) if pieces else []


## The roles in a rule's If lines, and with `found` once they hold.
func roles(rule: Dictionary, found := false) -> Dictionary:
	var r := lines.rule_roles(rule.get("when"))
	r["rule"] = true
	return lines.with_ifs(r, rule.get("if", [])) if found else r


## A new rule that starts `on`: its number, or -1 when there are 24.
func add_rule(on: String) -> int:
	if not is_on() or rules().size() >= Contract.MAX_GAME_RULES:
		return -1
	history.before_pieces()
	_game().get_or_add("rules", []).append({"when": lines.new_line(CreatorLines.Part.WHEN, on, {}), "then": []})
	edited.emit()
	return rules().size() - 1


## Puts `rule` in place of rule `i`; `tag` merges quick repeats (typing).
## Lines for somebody who isn't there any more are for whoever is.
func set_rule(i: int, rule: Dictionary, tag := "") -> void:
	if i < 0 or i >= rules().size():
		return
	history.before_pieces("game.rule%d.%s" % [i, tag] if tag != "" else "")
	rule = rule.duplicate(true)
	if (rule.get("if", []) as Array).is_empty():
		rule.erase("if")
	lines.settle(CreatorLines.Part.IF, rule.get("if", []), roles(rule, true))
	lines.settle(CreatorLines.Part.THEN, rule.get("then", []), roles(rule, true))
	rules()[i] = rule
	edited.emit()


func move_rule(i: int, by: int) -> void:
	var to := i + by
	if i < 0 or to < 0 or i >= rules().size() or to >= rules().size():
		return
	history.before_pieces()
	var r: Dictionary = rules()[i]
	rules().remove_at(i)
	rules().insert(to, r)
	edited.emit()


func copy_rule(i: int) -> void:
	if i < 0 or i >= rules().size() or rules().size() >= Contract.MAX_GAME_RULES:
		return
	history.before_pieces()
	rules().insert(i + 1, (rules()[i] as Dictionary).duplicate(true))
	edited.emit()


func remove_rule(i: int) -> void:
	if i < 0 or i >= rules().size():
		return
	history.before_pieces()
	rules().remove_at(i)
	if rules().is_empty():
		_game().erase("rules")
	edited.emit()


## A piece was just put down: rule lines still waiting for one of its kind
## take it. The caller keeps the undo step.
func placed(name: String) -> void:
	if not is_on() or name == "" or not pieces.has(name):
		return
	for r: Dictionary in rules():
		for l in pieces.rule_lines(r):
			for f: Dictionary in l.def.get("fields", []):
				if f.type == "piece" and String(l.line.get(f.name, "")) == "" and pieces.check_value(f, name) == "":
					l.line[f.name] = name
