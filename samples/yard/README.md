# yard

The Build Yard, through the plaza's west arch: claim a workbench and copy Rivet's blueprints with coloured blocks for stars, keep a free build of your own, build live against other visitors in a build-off that everyone in the arena votes on, or enter the theme of the day. The winners' builds stand in the Hall. It is the example of the 0.4.0 building kit: build canvases, blueprints with their pictures, saved builds, `player.role` for moderators and the HUD's `if` and timer chips.

`generate.py` is the source of truth. It builds the yard with the voxel kit in `tools/gltfgen` (0.25 m cubes, about 39k triangles), draws the twelve blueprints (`blueprints.py`) and Rivet (`rivet.py`), and writes the game's files. Like the farm, the rules, panes and `logic.json` are committed so they can be read as an example (`--check` fails when they differ from what the script writes); the models, blueprints, sounds and nav graph are not.

```
python3 samples/yard/generate.py            # write the space, its models, blueprints and logic
python3 samples/yard/generate.py --check    # CI: fail if a committed file is stale
python3 tools/build.py test logic           # every space's logic scripts, the yard's 8 among them
python3 tools/build.py shots yard           # pictures from the yard's cameras
cd server && go run ./cmd/wsd validate ../samples/yard
```

## How to play

1. Rivet, the foreman by the red shed, says hello on your first visit. Talk to him for help, or ask him to **show you a free bench** and he walks you there.
2. Six workbenches stand along the north wall, each with a sign. Press a **Free bench** sign and pick **A blueprint** or **My free build**. The bench is yours while you're in the yard, and for three minutes after you leave (a dropped phone keeps it); meanwhile its sign says it is held for you.
3. **Blueprints.** Pick one from the list (each with its picture, size and your best stars) and it shows on the bench as a blue outline. Fill it with the right colours: the HUD's match chip counts up. At 100 % it finishes by itself; from 90 % you can press your bench's sign and **Done**. One star for Done, two for 100 %, three for 100 % within par. Builder blueprints open at 6 stars, Master ones at 12. Your best stars and time per blueprint are saved.
4. **Free build.** Build anything. It is saved with you (every 20 s while you build, when you switch, when you leave and with **Save now**) and comes back on whichever bench you claim next, also after the server restarts.
5. **Build-off.** Press **Join** on the Build-off board at the arena. With two builders a 30 s countdown starts (up to eight join; a full board starts in 5 s). Everyone gets a bench in the arena, the theme and six minutes. Then each build lights up in turn for 15 s and everyone in the arena rates it from 1 to 5 stars (not their own). The best average wins, its builder's **wins** go up, and the build moves into the Hall of builds, pushing the oldest out. Leaving before the start takes you off the board; a builder who leaves mid-round keeps their build in the vote, and with one builder left the round is off.
6. **Theme of the day.** The board by the contest plinths in the south-west shows today's theme (a new one at midnight, Singapore time). Press **Enter my free build** to put your saved free build on the first plinth (one entry each; entering again replaces it, **Take my entry back** removes it). Walk up to a plinth's easel and **Rate** it from 1 to 5 stars (not your own; rating again changes your stars). At midnight the entry with the best average and at least 3 ratings goes into the Hall, labelled with its builder and the date, and the plinths clear for the new theme. Up to 16 entries take part; the 8 newest stand on the plinths.
7. After a build-off, every builder sees **Keep my build** on the results: it becomes their free build, to enter in the theme of the day or keep working on.
8. The **Top builders** board by the path ranks the five builders with the most build-off wins and the five with the most stars.

Moderators and owners (from `wsd.toml` or the app) see **Clear this build** on someone else's bench sheet; the admin page's Builds tab draws and clears every canvas and saved build ([docs/hosting.md](../../docs/hosting.md#admin-page)).

The numbers live in `logic/yard.json` (how long a bench is held, the build-off's times, how many builders, Done's line, the theme of the day's entries and ratings) and the themes in `logic/themes.json`, which the rules read at run time: change one and restart, no code needed. A new blueprint is a drawing in `blueprints.py` (a function and a `CATALOGUE` row) and a run of the generator, which writes its `.vox`, its picture, its par and its row in the picker.

## Files

| File | What |
| --- | --- |
| `generate.py` | The yard itself: brick wall with the leafy arch back to the plaza, six workbenches with pegboards, Rivet's shed and counter, the arena (eight benches, glow plates, podium), the Hall's eight plinths, the theme of the day's eight contest plinths with their easels and board, crane, scaffolds, block stacks, lamps, trees; spawns `arch`, `arena` and `ring1`..`ring8`; the cameras for `build.py shots` (the first, `above`, is the thumbnail) |
| `yard_rules.py` | Writes `logic/rules.json` and `panes/*.json`: benches, blueprints, the build-off machine, voting, the Hall, Rivet and the boards |
| `blueprints.py` | The twelve blueprints in three tiers (Starter: crate, mushroom, tree, duck; Builder: boat, rocket, windmill, house; Master: lighthouse, robot, balloon, castle) and the 16 colours; writes `blueprints/*.vox` and `logic/blueprints.json` (name, tier, blocks, par, next) |
| `rivet.py` | Rivet the foreman as a voxel VRM (hard hat, beard, hi-vis vest, tool belt) |
| `logic.json` | Public: 30 canvases (`bench1`..`bench6`, `ring1`..`ring8`, `hall1`..`hall8`, `contest1`..`contest8`, all 16³ cells of 0.25 m), the `blocks` palette, the `signs` and `contest_signs` sets, the glow plates, the arena zone, Rivet (nav `auto`), 9 panes, 3 sounds (`done` bursts confetti), 4 HUD chips (stars, wins, the match while copying, the build-off timer), `min_app` 0.4.0 |
| `logic/rules.json` | The rules; private room variables `claim`, `away`, `held_key` (who holds each bench), `builder_ids`, `builder_names`, `vote_sum`, `vote_n`, `voted`, `avg`, `places` (secret until the results); procs keep the bench and round logic in one place; machine `off` (idle, lobby, building, voting, results); saved: stars, wins, best stars and times, the theme deck, the Hall's labels |
| `logic/tests/*.json` | Claiming, holding and freeing benches; stars at 90 %, 100 % and par, and tiers; the free build after a restart; a moderator's clear; a whole build-off with the Hall; leavers; Rivet leading the way; the theme of the day (entering, rating, the midnight winner, taking an entry back) |
| `logic/bots.json` | The load test's script (`loadbot -play`): 50 bots claim benches and build, join the build-off and rate builds, for 5 minutes in CI |
| `panes/*.json` | A bench's sheet (claim, the blueprint's match with **Done** pinned, the free build, held for whom, the moderator's clear), the blueprint picker, the finished sheet (stars, time, par, best, next), the rating sheet, the Build-off and Top builders boards, the theme of the day's board and rating sheet, Rivet's dialogue |

`logic/` is never served, so nobody can read the votes before the results. Apps older than 0.4.0 cannot draw canvases, so the yard asks them to update (`min_app`) rather than show empty benches. A canvas's owner (a key id, never a name) goes to apps so a builder someone has blocked shows as "Hidden build".

## Hosting

The main Docker image (`deploy/Dockerfile`) builds and serves the yard at `/yard`. Stars, wins, free builds and the Hall are saved data: point `[store] path` at the data volume ([docs/hosting.md](../../docs/hosting.md#saved-data)).
