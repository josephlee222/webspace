# samples

Sample spaces used by tests, demos and the milestone gates. Each space is a folder with a `space.json` manifest and its scene.

| Space | What it is for |
| --- | --- |
| [`plaza/`](plaza/) | M1 offline space: walking, collision, stairs, ramps, spawn points, about 48k triangles. Its north gate is a portal to the gallery |
| [`gallery/`](gallery/) | M3 second space: a sculpture hall with a portal back to the plaza and a same-space link to its mezzanine, about 6k triangles |
| [`gate/`](gate/) | Two wsd configs that serve plaza and gallery from different servers (Gate M3) |

Serve them all locally with `cd server && go run ./cmd/wsd serve --dir ../samples`. Generators share `tools/gltfgen/spacegen.py` (`SpaceScene`: meshes per material, OMI colliders, spawn points, OMI_link portals) and `python tools/build.py assets` runs every `samples/*/generate.py`.

## Gate M3: a portal from one server to another

```
cd server
go run ./cmd/wsd serve --config ../samples/gate/server-a.toml   # plaza on :8080
go run ./cmd/wsd serve --config ../samples/gate/server-b.toml   # gallery on :8081
```

Open `<server-a>:8080/plaza`, walk through the north gate: the card says "Another server: …:8081" and you arrive at the gallery's `entrance` spawn. Back returns you in front of the gate. Each server sends the other's path on with a `[[redirect]]` (307), so the plaza's `../gallery` link reaches server B. On a LAN, replace `127.0.0.1` in both files with the machines' addresses.
