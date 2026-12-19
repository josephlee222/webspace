# quiz

The quiz room: a voxel hall off the gallery where everyone in the room plays the same quiz. It is the end goal of space logic and panes, and an example of both.

`generate.py` is the source of truth. It builds the hall with the voxel kit in `tools/gltfgen` (0.125 m cubes, about 48k triangles) and writes the quiz's files. Unlike the plaza's, the logic files are committed, so the Go tests and `wsd logic test` read them without building the space; `generate.py --check` fails when they differ from what the script writes.

```
python3 samples/quiz/generate.py            # write the space and its logic
python3 samples/quiz/generate.py --check    # CI: fail if a committed file is stale
cd server && go run ./cmd/wsd logic test ../samples/quiz ../samples/quiz/logic/tests/full_game.json
python3 tools/build.py shots quiz           # pictures from the generator's cameras
```

## How a game goes

1. **Lobby**: the screen says how to play. Anyone presses the red button on the podium (or the screen's Start button).
2. **Starting** (5 s): the room picks 8 questions from `logic/questions.json` and everyone's score goes back to 0.
3. **Asking** (up to 20 s): the screen shows the question, a countdown and how many have answered (not the options: four long ones don't fit under a long question). Each player's own answer sheet opens by itself with the question and four answers (A red circle, B blue triangle, C yellow square, D green diamond, as the app draws them). Players pick on the sheet, with keys 1 to 4, or by walking to a column and pressing it. One pick a question. When everyone has picked, the reveal comes at once.
4. **Reveal** (5 s): the screen shows the right answer, every sheet ticks it, the right column's spotlight stays on, and each player hears and reads how they did. A right answer scores 500 points plus up to 500 more for the time left on the room's clock.
5. After 8 questions, **results** (20 s): the top five on the screen, the winner in the chat, and a Play again button; someone playing alone reads how they did ("You scored 3 of 8") instead. Then back to the lobby.

Someone who joins mid-game plays from the next question (or this one, if it is still open). A phone that drops and comes back within 60 seconds keeps its score and its pick (players are recognised by their key).

## What stays on the server

`logic/` is never served. The questions, the right answer, each player's pick and the points it earns are private variables; the public score changes only at the reveal, and a player's pick goes only to their own sheet (a personal pane). `server/internal/logic/quiz_test.go` plays 8 rounds and checks every message each player's app would get (and what an app joining mid-question gets) for the answer, others' picks and private variables.

## Files

| File | What |
| --- | --- |
| `logic.json` | Public: 5 interactables (`start`, `answer_a` to `answer_d`), 4 lights (the columns' spots), 5 panes, 4 sounds |
| `logic/rules.json` | The rules: machine `quiz` (lobby, starting, asking, reveal, results), timers `phase`, `question`, `refresh` |
| `logic/questions.json` | 32 questions, each with 4 options (`{text, value}`) and the index of the right one |
| `logic/tests/full_game.json` | A whole game with three players (fast, slow, wrong, a dropped phone, a leaver, a rejoin), run by `python tools/build.py test logic` |
| `logic/tests/solo_game.json` | One player alone: the results say "You scored 3 of 8, 3000 points!" instead of naming a winner |
| `panes/lobby.json`, `question.json`, `results.json` | The big screen (one shows at a time); made 3.2 m wide for the 7.2 m screen, so they show 2.25 times as big |
| `panes/scores.json` | The scoreboards on both long walls (`ranking('score', 6)`), made smaller than their boards so the names read from across the hall, under a glowing strip |
| `panes/answer.json` | Each player's answer sheet; it has no place in the scene |

To add questions, edit `QUESTIONS` in `generate.py` (the right answer first; the script spreads the right answers over A to D) and run it. The load bot plays the quiz too: `go run ./tools/loadbot -url http://127.0.0.1:8080/quiz -n 16 -quiz 1 -d 180s -area 7` (CI runs it).
