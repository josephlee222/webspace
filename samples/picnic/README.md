# picnic

Picnic Park, through the green door in the plaza's garden: picnic tables to sit at, a pond, a lemonade kiosk with a bell, an acorn hunt, a running loop round the lawn, a quiz board, a vegetable patch, a sandbox bench and a little stage. It is the example of what the in-app space editor makes: every piece kind an app of its age has is used once or more, and nothing in it needs code.

Unlike the other samples it has no generator. The folder is a voxel space source in the editor's own format (`voxspace.json` + `voxels/*.vox`), so the app's editor opens it as it is and saves it back byte for byte. The park was laid out with the voxel kit's shapes (`tools/gltfgen/voxel.py`) and written with `voxspace.dumps`, the same writer the editor's save matches; from here on, edit it in the editor or by hand. `client/tests/test_picnic_source.gd` keeps that promise: the source opens with nothing to fix, uses every piece kind, and an untouched save leaves every file unchanged.

```
python3 tools/build.py space samples/picnic     # build it (wsd build): scene, logic, panes, sets, sounds
python3 tools/build.py test logic               # its 4 logic tests with every other space's
python3 tools/build.py shots picnic             # pictures from its cameras (the first, overview, is the thumbnail)
cd server && go run ./cmd/wsd validate ../samples/picnic
```

## What's in it

| Where | Pieces |
| --- | --- |
| South gate | The portal home to the plaza (`picnic_gate`), a welcome sign, the notice board, Hazel (a guide who walks you to the pond), the teleport pad to the pond |
| Lawn | Three picnic tables with 12 seats, 12 acorns to find (each comes back after two minutes) and the acorn board, three lamps along the path |
| Running loop | A race from the start flag by the gate through three checkpoints round the lawn; the best lap and who ran it show on its board |
| Kiosk | The LEMONADE neon sign, the bell (a chime, a toast, and the pantry door opens for 8 seconds), a picture of balloons on the pantry wall |
| West | The quiz board (three questions, everyone nearby plays), the stage with a pad that turns on its spotlight with a fanfare, the wind chimes |
| North corners | The vegetable patch (plant carrots, let them grow, harvest them for coins) and the sandbox build bench |
| North | The PICNIC letters behind the pond, the pond spawn |

Built, it is about 41k triangles (ground 0.25 m cubes, details 0.125 m, trees 0.5 m) and 63 draw calls, and needs a 0.4.0 app because of the pieces it uses; `wsd build` works that out from the pieces.

## Files

| File | What |
| --- | --- |
| `voxspace.json` | The source: three layers, spawns, seats, the cameras, the 23 pieces with their settings, and the editor's camera |
| `voxels/ground.vox`, `details.vox`, `foliage.vox` | The cubes, one MagicaVoxel file per layer |
| `space.json` | The manifest, written by the build (title, description, sky, thumbnail) |
| `thumbnail.png` | The front page card, from the `overview` camera |
| `logic/tests/*.json` | The bell and the pantry door; the acorn hunt (one score per acorn, coming back, two players); the race lap, the teleport pad and the vegetable patch; the quiz with two players |

Everything else (`scene.glb`, `logic.json`, `panes/`, `sets/`, `sounds/`) is written by the build from the pieces and is not committed.
