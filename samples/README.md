# samples

Sample spaces used by tests, demos and the milestone gates. Each space is a folder with a `space.json` manifest and its scene.

| Space | What it is for |
| --- | --- |
| [`plaza/`](plaza/) | M1 offline space: walking, collision, stairs, ramps, spawn points, about 48k triangles |

Serve them all locally with `cd server && go run ./cmd/wsd serve --dir ../samples`.
