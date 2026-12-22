# Neon City (sample space)

A voxel megacity at night (0.4.0 M24), reached from the plaza's Neon City ring: a 576 m square of 36 cells of 96 m round the Spire Plaza, with neon streets, rain, flying traffic and a megacity skyline. It is the heavy sample for district streaming and per-view budgets.

- `generate.py` writes the base `scene.glb` (the ground with the canals' trenches, the Spire and its plaza, the maglev loop on pillars with its depot spur and four stations, the 4 m skyline round the city, the sky lanes and the canals' water taxis, the colliders along the quays and over the bridges, spawns, the portal home to `../plaza`) and every district.
- `districts.py` draws each cell with the city kit (`tools/gltfgen/citykit.py`): the Spire ring, the Neon Market, the Arcology Stacks, the Rooftop Gardens, Corporate Row (office towers, sky bridges, giant billboards, holo ads), the Canal Quarter (two canals under bridges, quays, canal houses, the open-air club in C6) and the Docks (cranes, container yards, the maglev depot in E5, the substation in F6).
- `life.py` (0.4.0 M24-E) adds what moves and what you can do, from the shared numbers in `layout.py`: the maglev's two pods running the loop with a stop at each station (`city_rules.py` times it from `TRAIN_SPEED` and `DWELL`), the express lift to the Sky Deck 300 m up, the substation's blackout (every 15 minutes the power fails for 3; anyone who throws the switch at its gate brings it back early), 24 data shards to find, Mei's noodle bar and courier runs to the Stacks drop with a best-time board on the arcade, the City Pass at the plaza kiosk, the news ticker, and 13 NPCs (Vex the guide, a patrol robot, Jin the busker, three cats, six wanderers) walking `logic/nav.json`. `creatures.py` makes the cats and the robot, `city_sounds.py` the chimes and the club's beat.
- `city_tests.py` writes the logic scripts in `logic/tests` (`python3 tools/build.py test logic --city` runs them once the city is generated) and `logic/bots.json`, the load test's script (CI plays it with 30 bots for 5 minutes).
- `props.py` writes the hero props in `props/` (`.vox`, city colours only): the noodle cart, arcade cabinets, hover bikes and the club stage. Open them in MagicaVoxel; run `python3 samples/city/props.py` after changing the script.

Each cell streams in three rings ([docs/performance.md](../../docs/performance.md#chunk-streaming-clientruntimechunk_streamergd)):

| Ring | Cubes | Load / free | Triangles a file |
| --- | --- | --- | --- |
| near (every cell) | 0.25 m streets, 0.5 m towers | 40 / 60 m | 47k to 140k |
| mid (every cell) | 1 m (from 4 m below the streets, so the canals show) | 250 / 300 m | 4k to 18k |
| far (every cell) | 4 m | always | under 2k |

Each view stays within about 5% of 350k triangles (the Medium budget) at full range, and Medium's shorter rings bring it under; weaker tiers shorten them further. The canals' water lies 2 m below the streets: the base scene cuts the same trench in its ground (its lower layer is the water seen from afar) and keeps people out with walls behind the quay rails and decks at the bridges, whatever has streamed in.

It is heavy (about 235 MB of districts before packing, 37 MB after), so the usual commands skip it:

```
python3 samples/city/generate.py             # about 1 min on 4 cores; --check fails if space.json is stale
python tools/build.py pack samples/city      # writes build/packed/city
wsd validate build/packed/city
```

`docker build -f deploy/Dockerfile --build-arg SAMPLES=city .` builds an image serving only the packed city. GUT `test_city.gd` walks through it with all three rings streaming (CI runs it with `WEBSPACE_CITY=1`), and `views.json` holds the views `tools/shots` renders.
