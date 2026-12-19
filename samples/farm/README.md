# farm

A farm game in voxels, through the plaza's south arch: buy a plot, plant seeds from Mabel, come back when they are ripe, sell the harvest and climb the Top farmers board. Everything a farmer owns is saved on the server, so crops keep growing while nobody is there. It is the example of the v0.3 game kit: prop sets, saved data, NPCs, HUD stats and `min_app`.

`generate.py` is the source of truth. It builds the farm with the voxel kit in `tools/gltfgen` (0.25 m cubes, about 47k triangles), makes Mabel, the hens and the plot models, and writes the game's files. Like the quiz, the rules, panes and `logic.json` are committed so they can be read as an example (`--check` fails when they differ from what the script writes); the models, sounds and nav graph are not.

```
python3 samples/farm/generate.py            # write the space, its models and logic
python3 samples/farm/generate.py --check    # CI: fail if a committed file is stale
python3 tools/build.py test logic           # every space's logic scripts, the farm's 7 among them
python3 tools/build.py shots farm --hours 12,18.6   # pictures at noon and dusk
cd server && go run ./cmd/wsd validate ../samples/farm
```

## How to play

1. You start with **50 coins** (top-left chip) and an empty basket (the leaf chip).
2. Walk into the field and press a **For sale** plot. Your first plot costs 20 coins, then 60, 150 and 400; one farmer holds at most 4.
3. Talk to **Mabel** at the striped stall and buy seeds. Then press your plot (Plant) and pick a crop.
4. The crop sprouts, grows and turns ripe while you are away. Press a ripe plot to harvest it into your basket.
5. Sell the basket to Mabel. The **Top farmers** board by the path shows the ten richest farmers; the **Prices** board opposite shows what each crop costs and earns.

| Crop | Seed | Grows in | Harvest | Sells for |
| --- | --- | --- | --- | --- |
| Carrot | 5 | 3 min | 2 | 6 each |
| Tomato | 12 | 15 min | 3 | 9 each |
| Pumpkin | 30 | 2 h | 1 | 75 |
| Sunflower | 60 | 8 h | 2 | 80 each |

Coming back on a new day (Singapore time) pays a **daily bonus** of 10 coins. A farmer who stays away **30 days** loses their plots: they go back on sale (the price is not refunded) and the crops on them are gone. Everything else (coins, basket, seeds) waits for them.

The numbers live in `logic/crops.json` and `logic/farm.json`, which the rules read at run time: change a price there and restart, no code needed. Adding a crop means a new entry in `crops.json`, a drawing in `plot_models.py` (`CROP_DRAW`) and running the generator, which adds its rules, pane rows and three models.

## Files

| File | What |
| --- | --- |
| `generate.py` | The farm itself: hedge and leafy gate, field, stall, boards, well, coop, barn, orchard, lamps; spawns `gate` and `yard`; the cameras for `build.py shots` (the first, `above`, is the thumbnail) |
| `farm_rules.py` | Writes `logic/rules.json` and `panes/*.json` from the data: plot, Mabel, visit and board rules |
| `plot_models.py` | The plot set's 14 models: the For sale sign, bare soil and each crop as sprout, growing and ripe (under 1 500 triangles each) |
| `mabel.py`, `hen.py`, `characters.py` | Mabel as a voxel VRM (a skinned humanoid, so she walks and waves like any avatar) and the hen as a voxel creature with idle and walk clips; `characters.py` is the small sculpting kit both use |
| `logic.json` | Public: the `plots` set (a 6 x 4 grid), the NPCs (Mabel and 4 hens, nav `auto`), 4 panes, 2 sounds, the HUD chips, `min_app` 0.3.0 |
| `logic/rules.json` | The rules; private room variables `owner`, `names`, `crop`, `ready`, `seen`; keyed timers `grow` and `lease`; saved: the plots, the timers and every farmer's coins, basket and seeds |
| `logic/tests/*.json` | First visit, buying and planting, growing and selling, a restart (crops keep growing), a second farmer, a full field, the daily bonus and the 30-day return |
| `logic/bots.json` | The load test's script (`loadbot -play`): 50 bots buy, plant, buy seeds and sell for 5 minutes in CI |
| `panes/plot.json`, `mabel.json` | A plot's sheet (buy, plant, what grows and when it is ripe) and Mabel's dialogue (seeds, selling) |
| `panes/prices.json`, `top.json` | The two boards by the path (`saved_ranking('coins', 10)`, refreshed at most every 5 s) |

`logic/` is never served, so nobody can read who owns what beyond what the plots show. Apps older than 0.3.0 cannot draw the plots or the HUD, so the farm asks them to update (`min_app`) rather than show a broken game.

## Hosting

The main Docker image (`deploy/Dockerfile`) builds and serves the farm at `/farm`. Saved data needs a store that outlives a deploy: point `[store] path` at the data volume, for example `path = "/data/logic.db"` and `backup_dir = "/data/backups"` ([docs/hosting.md](../../docs/hosting.md#saved-data)). Without it the farm still runs, but every deploy starts it over.
