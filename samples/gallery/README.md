# gallery

The second sample space (build plan M3.7): a 16 x 30 m sculpture hall.

`generate.py` is the source of truth (standard library only, byte-identical output on every OS); the `.glb` is not committed.

```
python3 samples/gallery/generate.py            # write scene.glb + space.json
python3 samples/gallery/generate.py --check    # CI: fail if space.json is stale
```

| Feature | Where | Used by |
| --- | --- | --- |
| Portal `plaza_gate` → `../plaza#gallery_door` | south end, facing into the hall | M3 cross-space travel and Back |
| Spawn `entrance` (default), spawn `mezzanine` | in front of the portal; on the deck | arrival, `#fragment` spawns |
| Floor pad `mezzanine_pad` → `#mezzanine` | north, in front of the deck | same-space link: teleports, no card |
| Mezzanine (2.4 m) with 8 stairs | north end, stairs on the east side | collision, step height |
| Six pedestals with sculptures, paintings, benches | along the hall | draw calls stay at 10 (one mesh per material) |

The plaza's north gate links here with `../gallery#entrance`.
