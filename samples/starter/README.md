# Starter

A voxel space (docs/voxel-spaces.md). `voxspace.json` lists the layers,
spawns, portals and cameras; each layer's cubes are in `voxels/*.vox`.

Edit the cubes in a voxel editor that opens MagicaVoxel files (Goxel,
MagicaVoxel, Avoyd): keep the palette, and keep models unrotated. Then
build and look:

    python tools/build.py space samples/starter
    python tools/build.py shots samples/starter
    cd server && go run ./cmd/wsd serve --dir samples
