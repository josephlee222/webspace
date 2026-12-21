# Neon City (sample space)

A voxel megacity at night (0.4.0 M24): a 576 m square of 36 cells of 96 m round the Spire Plaza, with neon streets, rain, flying traffic and a megacity skyline. It is the heavy sample for district streaming and per-view budgets.

- `generate.py` writes the base `scene.glb` (the ground, the Spire and its plaza, the 4 m skyline round the city, traffic lanes, spawns, the portal home to `../plaza`) and every district.
- `districts.py` draws each cell with the city kit (`tools/gltfgen/citykit.py`): the Spire ring, the Neon Market, the Arcology Stacks and the Rooftop Gardens are drawn in full; the other cells are filler towers until their districts land (M24-D).
- `props.py` writes the hero props in `props/` (`.vox`, city colours only): the noodle cart, arcade cabinets, hover bikes and the club stage. Open them in MagicaVoxel; run `python3 samples/city/props.py` after changing the script.

Each cell streams in three rings ([docs/performance.md](../../docs/performance.md#chunk-streaming-clientruntimechunk_streamergd)):

| Ring | Cubes | Load / free | Triangles a file |
| --- | --- | --- | --- |
| near (drawn cells) | 0.25 m streets, 0.5 m towers | 40 / 60 m | 95k to 140k |
| mid (every cell) | 1 m | 250 / 300 m | 5k to 18k |
| far (every cell) | 4 m | always | under 2k |

Each view stays near 350k triangles (the Medium budget) at full range; weaker tiers shorten the rings.

It is heavy (about 180 MB of districts before packing, 30 MB after), so the usual commands skip it:

```
python3 samples/city/generate.py             # about 1.5 min on 4 cores; --check fails if space.json is stale
python tools/build.py pack samples/city      # writes build/packed/city
wsd validate build/packed/city
```

`deploy/city.Dockerfile` builds an image serving only the packed city. GUT `test_city.gd` walks through it with all three rings streaming (CI runs it with `WEBSPACE_CITY=1`), and `views.json` holds the views `tools/shots` renders.
