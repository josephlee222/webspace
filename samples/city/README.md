# City (sample space)

A heavy sample for streaming and performance checks: a 384 m × 288 m city in 12 streamed chunks of 96 m, each with four blocks of towers, streets, lamps and trees. The base `scene.glb` holds only the ground, three spawn points (`center`, `west`, `north`) and a portal home (`../plaza`).

| | Generated | Packed (`tools/pack`) |
| --- | --- | --- |
| Files | 340 MB (PNG textures) | 27 MB (meshopt + KTX2) |
| Per chunk | ~30 k triangles, 7 draw calls, 3 × 2048 px textures | ~2.2 MB download, 16 MiB of GPU textures |
| All 12 chunks | ~350 k triangles | ~192 MiB of GPU textures, which is why it streams |

It is heavy, so the usual commands skip it:

```
python tools/build.py assets --city          # or: python samples/city/generate.py (about 20 s)
python tools/build.py pack samples/city      # about 1 min; writes build/packed/city
wsd validate build/packed/city
```

`deploy/city.Dockerfile` builds an image serving only the packed city. GUT `test_city.gd` walks through it with chunk streaming (CI runs it with `WEBSPACE_CITY=1`).
