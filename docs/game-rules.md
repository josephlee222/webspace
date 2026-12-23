# Game rules

Turn a voxel space into a game with rounds: teams, a clock, points, lives and winners, and rules made of When, If and Then lines instead of code.

**For:** space makers who want a team arena, a coin rush, an obstacle run or a last-one-standing game, and contributors adding lines to the list.

In the app, the editor's **Game** tool makes one with menus ([creating.md](creating.md#games)). A game is the `game` part of `voxspace.json` (version 10, 0.5.0). The build turns it into ordinary [space rules](logic.md), so a space may have a game, [pieces](pieces.md) and rules of its own at once. The room runs the rules; apps only show the clock, the scores and the result, so nobody can give themselves points.

```json
"game": {
  "title": "Hold the middle",
  "teams": [ { "name": "Red", "colour": "#e5484d" }, { "name": "Blue", "colour": "#3e7bfa" } ],
  "round": { "seconds": 180, "players": 2, "wait": 10 },
  "win": { "by": "first", "target": 60 },
  "rules": [
    { "when": { "on": "round_start" }, "then": [ { "do": "toast", "text": "Get to the ring!" } ] },
    { "when": { "on": "every", "seconds": 1 },
      "if": [ { "is": "only_in", "zone": "ring" } ],
      "then": [ { "do": "points", "who": "team", "by": 1 } ] }
  ]
},
"pieces": [
  { "kind": "team_start", "name": "red1", "position": [-8, 0, 0], "yaw": 270, "settings": { "team": "team1" } },
  { "kind": "team_start", "name": "blue1", "position": [8, 0, 0], "yaw": 90, "settings": { "team": "team2" } },
  { "kind": "zone", "name": "ring", "position": [0, 0, 0], "settings": { "width": 6 } },
  { "kind": "round_board", "name": "board", "position": [0, 0, -10] }
]
```

## Setting up

| Field | Meaning |
| --- | --- |
| `title` | The game's name, up to 40 characters |
| `teams` | 2 to 4 teams, each a `name` (up to 16 characters) and a `colour`. Leave it out and everyone plays for themselves |
| `round.seconds` | How long a round lasts, 15 to 3600 (default 180). A round always ends when its time runs out |
| `round.players` | How many people it takes to start, 1 to 16 (default: one for each team) |
| `round.start` | `auto` (the default: a round starts by itself once enough people are here) or `button` (someone presses a button with a `start_round` line) |
| `round.wait` | Seconds of countdown before a round, 0 to 60 (default 10) |
| `win.by` | Who wins: `most` points when the time is up (the default), `first` to reach `win.target`, the `last` one or team with lives, or everyone `together` when their points add up to `win.target` |
| `lives` | Lives each player starts a round with, 0 to 20 (default 3 for `last`, else 0: no lives) |
| `keep_wins` | `true`: each player's wins and the last five results are still there tomorrow |
| `counters` | Up to 8 numbers of your own (below) |
| `rules` | Up to 24 rules (below) |

## How a round goes

1. **Waiting** until enough people are here (or someone presses the button).
2. **Starting**: the countdown. If people leave and too few are left, it stops.
3. **Playing**: teams are filled evenly, with as few people as possible changing sides; points, lives, counters and pick-ups go back to their start; everyone goes to their start.
4. **Results** for 8 seconds, then the next round.

Someone who joins during a round plays at once, except in a `last` game, where they watch until the next one. Someone whose phone drops out and comes back within a minute keeps their points, lives and side. A tie is a draw. With `first` and `together`, a round where nobody reaches the target ends with the time: `first` goes to the most points, `together` is lost.

Teams start at their `team_start` pieces, or those for `any` team; without one, at the space's spawn point.

## What players see

The app draws the game itself ([ui-screens.md](ui-screens.md#games)), so every game reads the same way and a space needs no HUD of its own for it:

- **A score bar** at the top: each team's mark, name and score with yours outlined, the clock between them, and in a game without teams your points and place. Lives show with a heart, counters beside the space's other numbers.
- **A line under it** says who the room waits for, when the round starts, and for the first seconds which team you are on and how to win.
- **The countdown** counts the last three seconds in large numbers.
- **The result**: who won, what you scored and the places, with confetti for the winners. Nobody has to close it.
- **Teams**: a ring on the ground under each player, and a line under their name.
- **Pick-ups** turn and bob. Up close they shrink away when taken and grow back.

Each team has a shape as well as a colour: a circle, a square, a triangle and a diamond, in the order of `teams`. The bar, the rings, the name tags and the result all use it, so nobody has to tell colours apart to play. Pick colours that differ in brightness too, and give the teams names people can say.

## Rules

A rule is one **When** line, up to three **If** lines that must all hold, and up to six **Then** lines that happen in order.

| `when.on` | Fields | It happens when |
| --- | --- | --- |
| `round_start`, `round_end` | | A round starts, or its result shows |
| `every` | `seconds` (0.5 to 600) | Again and again during a round |
| `enter`, `leave` | `zone` | Someone walks into or out of a zone |
| `touch` | `piece` | Someone walks into a pick-up, a hazard, a checkpoint or onto a pad |
| `press` | `button` | Someone presses a button |
| `join`, `quit` | | Someone comes into the space, or leaves it |
| `score` | `points` | A player reaches that score |
| `team_score` | `points` | A team reaches that score |
| `out` | | Someone loses their last life |

| `if[].is` | Fields | It holds when |
| --- | --- | --- |
| `round_on` | | A round is being played |
| `on_team` | `team` | That player is on the team |
| `only_in` | `zone` | People of exactly one team (or one player, without teams) are in the zone. In the Then lines `team` is that team |
| `score` | `who`, `than` (`above`, `below`), `value` | A player's or team's score is |
| `door_open` | `door` | A door piece is open |
| `counter` | `counter`, `than` (`above`, `below`, `exactly`), `value` | A counter is |
| `chance` | `percent` | That often, by chance |

`"not": true` turns an If line round. At most one `only_in` fits in a rule.

| `then[].do` | Fields | Does |
| --- | --- | --- |
| `points` | `who`, `by` | Gives points, or takes them (never below 0) |
| `lives` | `who`, `by` | Gives or takes lives; at 0 the player is out and watches |
| `send` | `who`, `to` | Sends to their start, or to a spawn point |
| `team` | `team` | Moves that player to a team |
| `counter` | `counter`, `change` (`add`, `set`), `by` | Changes a counter |
| `start_round` | | Starts the countdown, if enough people are here |
| `end_round` | `who` (`score`, `player`, `team`, `nobody`) | Ends the round: the scores decide, or that side wins |

Every line of a button works too: doors, lights, sounds, notices, showing and hiding ([pieces.md](pieces.md#when--then)). A notice (`toast`) also takes `who`. The timer lines belong to a button's own timer; in a game use `every`.

**Who** is `player` (whoever did it), `team` (their team, or the one an If line found), `everyone`, or `team1` to `team4`. A line that needs somebody is refused where nobody did anything: `round_start` has no `player`.

If and Then lines work in buttons and pads as well, with or without a game: a steps setting may be `{"if": [...], "then": [...]}`.

## Counters

```json
"counters": [
  { "name": "keys", "title": "Keys", "icon": "key", "each": true },
  { "name": "wood", "title": "Wood", "icon": "tree-pine", "start": 5 }
]
```

A counter is a number rules can change and ask about: `name`, `title` (up to 24 characters), `icon` (an icon name, [panes.md](panes.md#layout)), `each` (`true`: every player has their own), `start` and `show` (`false` keeps it off the screen). Counters go back to `start` with every round.

## Pieces for games

| Piece | What it is |
| --- | --- |
| `team_start` | Where a team starts, in its colour. Put down several and people spread over them |
| `zone` | A ring or a box on the ground that knows who is inside |
| `pickup` | Coins, hearts, stars, gems or keys to run into: points, a life or a counter. One piece holds up to 64 |
| `hazard` | Lava, spikes, water or a hidden area: sends people back, or takes a life |
| `checkpoint` | Where a hazard sends people back to, once they have reached it |
| `round_board` | A board with the clock, the scores and the last winners |

`hazard` and `checkpoint` work without a game too. In a game no piece may be called `game`, `game_...` or `count_...`: those names are the game's own.

## In your own rules

The build writes the game to `logic/pieces.json`, and rules of your own can read it like any variable ([logic.md](logic.md)):

| Name | Holds |
| --- | --- |
| `game_phase` | `'waiting'`, `'starting'`, `'playing'` or `'results'` |
| `game_round` | The round's number, from 1 |
| `game_scores` | The teams' scores, in order |
| `game_total` | Everyone's points together |
| `game_winner` | The side that won: a team's number, or a player's id without teams; 0 nobody, -2 everyone |
| `game_says` | The result in words, such as `Red wins` |
| `player.game_team`, `player.game_side` | The player's team, and the side they play for now (0: watching or out) |
| `player.game_score`, `player.game_lives`, `player.game_wins` | Their points this round, lives left and rounds won |
| `count_<name>` | A counter, or `player.count_<name>` when each player has their own |
| `timer.left('game_clock')` | Seconds left of the countdown, the round or the results |

Give points with `{"call": "game_points", "args": {"by": 5}}` (the current player), and lives with `game_hurt`: they check the round is on and end it when somebody wins.

## Adding a line

When, If and Then lines are data: `server/internal/pieces/library/steps.json`. A line has a `title` and `fields` (what the editor shows), and

- a **When** line `rules`: the space rules that start it (`{"$event": "enter", "of": "zone"}` is the event of the piece the field names);
- an **If** line `test`: an expression;
- a **Then** line `do`: actions.

The editor writes a line as a sentence from `says`, with `{field}` where a value goes and `{who:them}` or `{who:their}` for a person: `"Give {who:them} {by}"`. Where the words depend on a value it is a list, and the first whose `with` holds is used (`"<0"`: below zero, `"*"`: anything picked). An If line's `says_not` is its opposite, a When line has an `icon`, a number's `unit` its words for one and for more, and an optional field's `none` what leaving it empty means. `build.py strings` collects them all for translators.

`player`, `teams`, `lives` and `game` say what a line needs. For each `who` field the line can use `${who_side}`, `${who_if}` (an `each_player` condition) and `${who_score}`, for a counter `${counter_var}`, `${counter_each}` and `${counter_value}`, for a team `${team_n}`. The round itself is `library/shared/round.json`.

`server/internal/voxbuild/testdata/games` holds whole games with stand-in players who play them to the end; a test fails when a When or If line, or a Then line for games, is in none of them. Run them with `go test ./internal/voxbuild -run Games`, and measure a busy game with `-bench GameTick`: 24 rules and 16 people take about 0.12 ms of a 50 ms tick.

## See also

- [pieces.md](pieces.md): every piece, and lines on buttons and pads
- [games.md](games.md): games people come back to over days
- [logic.md](logic.md): what rules can do
- [voxel-spaces.md](voxel-spaces.md): the rest of `voxspace.json`
