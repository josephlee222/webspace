# gallery

The second sample space, in voxels: a 16 x 30 m art gallery with a mezzanine.

`generate.py` is the source of truth. It fills a 0.125 m voxel grid with the kit in `tools/gltfgen` (`voxel.py`, `voxmesh.py`, `voxfont.py`; needs numpy, which `python tools/build.py assets` installs) and writes `scene.glb` and `space.json`. The `.glb` is not committed. The output is byte-identical on every OS (integer maths, pinned numpy), so the committed `space.json` carries the scene's sha256.

```
python3 samples/gallery/generate.py            # write scene.glb + space.json
python3 samples/gallery/generate.py --check    # CI: fail if space.json is stale
python3 tools/build.py shots gallery           # pictures from the generator's cameras
cd server && go run ./cmd/wsd validate ../samples/gallery
```

## What is in it

| Feature | Where | Used by |
| --- | --- | --- |
| Portal `plaza_gate` → `../plaza#gallery_door` | south end, under a PLAZA sign, facing into the hall | cross-space travel and Back |
| Spawn `entrance` (default), spawn `mezzanine` | in front of the portal; on the deck | arrival, `#fragment` spawns |
| Portal `quiz_gate` → `../quiz#entrance` (a doorway), spawn `quiz_door` | west wall, under a QUIZ sign, in place of one painting | the quiz sample; the quiz's way back lands at the spawn |
| Floor pad `mezzanine_pad` → `#mezzanine` | glowing disc in the floor, north-west | same-space link: teleports, no card |
| Mezzanine (2.5 m) with 10 stairs of 0.25 m | north end, stairs on the east side | collision, step height (`test_gallery_sample.gd`) |
| Eleven generated voxel paintings with frames and lamps | long walls and on the deck's north wall | look |
| Six pedestals (bust, ring, tower, spheres, vase, blocks) behind rope barriers | down the middle | collision, look |
| A label for every artwork (17 panes `label_<name>`: title and description, from `ARTWORKS` in `generate.py`) | under each long-wall painting, right of each deck painting, on a stand by each pedestal | `logic.json` + `panes/` (written by the generator, not committed); tap one to read it in the sheet. Labels need wsd 0.2 (logic) |
| Coffered ceiling with 20 skylights, pilasters, wainscot, plank floor, benches, plants, reception desk, floor vases | around | triangle and draw-call load |

The generator's docstring lists the layout contracts the tests rely on. The plaza's north gate links here with `../gallery#entrance`.

About 60k triangles in four 16 m chunks, all in the voxel material (colours per vertex) plus glow for the lamps and skylights, 3.4 MB plain and about 540 KB packed. To change a label, edit `ARTWORKS` and run the generator. Warm interior light comes from the manifest's `environment` (sun, ambient, sky colours, crisp edges).
