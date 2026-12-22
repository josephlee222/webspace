# farm

A farm game in voxels, through the plaza's south arch: claim a free field, buy plots in it, plant seeds from Mabel, come back when they are ripe, sell the harvest and climb the Top farmers board. A farmer's plots and crops are saved with them, not with a field, so they come back on whichever field they claim next, grown for the time they were away. It is the example of the v0.3 game kit: prop sets, saved data, NPCs, HUD stats and `min_app`.

`generate.py` is the source of truth. It builds the farm with the voxel kit in `tools/gltfgen` (0.25 m cubes, about 43k triangles), makes Mabel, the hens and the plot models, and writes the game's files. Like the quiz, the rules, panes and `logic.json` are committed so they can be read as an example (`--check` fails when they differ from what the script writes); the models, sounds and nav graph are not.

```
python3 samples/farm/generate.py            # write the space, its models and logic
python3 samples/farm/generate.py --check    # CI: fail if a committed file is stale
python3 tools/build.py test logic           # every space's logic scripts, the farm's 6 among them
python3 tools/build.py shots farm --hours 12,18.6   # pictures at noon and dusk
cd server && go run ./cmd/wsd validate ../samples/farm
```

## How to play

1. You start with **50 coins** (top-left chip) and an empty basket (the leaf chip).
2. Walk down the lane west of the yard. Six small fields of four plots line it, each with a sign by its gate: press a **Free field** sign and claim it. The field is yours while you farm, and for three minutes after you leave (so a dropped connection or a quick trip to the plaza keeps it); then it is free for the next farmer. Meanwhile its sign turns dark with a gold rim and says whose it is and when it frees up, and pressing it tells you the same.
3. Press the plot by the gate that wears a price to buy it. Your first plot costs 20 coins, then 60, 150 and 400; a farmer has at most 4. Plots you bought are yours in any field you claim.
4. Talk to **Mabel** at the striped stall and buy seeds: pick how many with − and +, then Buy. Then press a bare plot of your field and pick a crop: **Plant** sows that plot, **Plant all** every empty plot of yours in the field.
5. The crop sprouts, grows and turns ripe, also while you are away. Press a ripe plot to harvest it into your basket. Next time, claim any free field: your crops are back on it, grown for the time you were gone.
6. Sell the basket to Mabel. The **Top farmers** board by the path ranks the ten farmers who earned the most coins from sales; the **Prices** board opposite shows what each crop costs and earns.

| Crop | Seed | Grows in | Harvest | Sells for |
| --- | --- | --- | --- | --- |
| Carrot | 5 | 3 min | 2 | 6 each |
| Tomato | 12 | 15 min | 3 | 9 each |
| Pumpkin | 30 | 2 h | 1 | 75 |
| Sunflower | 60 | 8 h | 2 | 80 each |

Each new day (Singapore time) pays a **daily bonus** of 10 coins: on your first visit that day, or at midnight if you are on the farm then. When all six fields are in use, a farmer who presses a sign sees whose they are and when a held one frees up, and can press **Tell me when one is free** to get a notice as soon as one is. Their crops are safe and keep growing meanwhile.

The numbers live in `logic/crops.json` and `logic/farm.json`, which the rules read at run time: change a price there and restart, no code needed. Adding a crop means a new entry in `crops.json`, a drawing in `plot_models.py` (`CROP_DRAW`) and running the generator, which adds its rules, pane rows and three models.

## Files

| File | What |
| --- | --- |
| `generate.py` | The farm itself: hedge and leafy gate, six fenced fields along a lane, stall, boards, well, coop, barn, orchard, lamps; spawns `gate` and `yard`; the cameras for `build.py shots` (the first, `above`, is the thumbnail) |
| `farm_rules.py` | Writes `logic/rules.json` and `panes/*.json` from the data: plot, Mabel, visit and board rules. |
| `plot_models.py` | The plot set's 15 models (fallow grass, a plot not bought yet with its price sign, bare soil and each crop as sprout, growing and ripe) and the field signs' 3 (free, taken, held for someone away), each under 1 500 triangles |
| `mabel.py`, `hen.py` | Mabel as a voxel VRM (a skinned humanoid, so she walks and waves like any avatar) and the hen as a voxel creature with idle and walk clips, both sculpted with the voxel character kit (`tools/gltfgen/voxchar.py`) |
| `logic.json` | Public: the `plots` set (24 points, field by field) and the `fields` set (6 signs), the NPCs (Mabel and 4 hens, nav `auto`), 5 panes, 2 sounds, the HUD chips, `min_app` 0.3.0 |
| `logic/rules.json` | The rules; private room variables `claim`, `claim_names` (who holds each field), `away` (fields waiting for their farmer), `crop`, `ready` (what grows on claimed plots); keyed timers `grow`, `release` (a field's three minutes) and `held_tick` (refreshes the held sign's countdown every 10 s); procs `show_field`, `show_held`, `paint_field` and `release_field` keep the field logic in one place, timer `day` (the bonus at midnight); saved: every farmer's coins, coins `earned`, basket, seeds, how many plots they bought and their crops (`my_crop`, `my_ready`). Fields belong to the room, so a restart frees them all |
| `logic/tests/*.json` | First visit and claiming, growing and selling, crops coming back on another field (also after a restart), a second farmer, all fields taken, the daily bonus, a field kept while away, its held sign, the shop's amounts, plant-all, coins earned |
| `logic/bots.json` | The load test's script (`loadbot -play`): 50 bots claim fields, buy, plant, buy seeds and sell for 5 minutes in CI |
| `panes/field.json`, `plot.json`, `mabel.json` | A field's sheet (claim it, whose it is, held for whom and for how long, all in use with **Tell me when one is free**), a plot's sheet (buy, plant, what grows and when it is ripe) and Mabel's dialogue (seeds by the handful, selling; its buttons pinned under the list). None has a Close button: closing the sheet sends `close` |
| `panes/prices.json`, `top.json` | The two boards by the path (`saved_ranking('earned', 10)`, refreshed at most every 5 s) |

`logic/` is never served, so nobody can read who owns what beyond what the plots show. Apps older than 0.3.0 cannot draw the plots or the HUD, so the farm asks them to update (`min_app`) rather than show a broken game.

## Hosting

The main Docker image (`deploy/Dockerfile`) builds and serves the farm at `/farm`. Saved data needs a store that outlives a deploy: point `[store] path` at the data volume, for example `path = "/data/logic.db"` and `backup_dir = "/data/backups"` ([docs/hosting.md](../../docs/hosting.md#saved-data)). Without it the farm still runs, but every deploy starts it over.
