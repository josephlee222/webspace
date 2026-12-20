# Packing a space

A space is served as authored, or packed for smaller downloads, less disk and less video memory. Packing is optional: the client opens both.

**For:** space makers and hosts who want smaller downloads.

```
python tools/build.py pack path/to/space -o build/packed
wsd validate build/packed/space
```

## What packing does

`tools/pack/pack.py` runs the pinned [gltfpack](https://github.com/zeux/meshoptimizer/tree/master/gltf) on every local `.glb` that `space.json` names (`scene`, `scene_desktop`, `chunks`), with `-c -tc -kn -km -ke -vpf -vtf`:

| Part | Result |
| --- | --- |
| Geometry | `EXT_meshopt_compression` + `KHR_mesh_quantization`. Positions stay floats (`-vpf`), so node transforms do not change and colliders, spawns and portals line up exactly. Texture coordinates stay floats too (`-vtf`): water flow, neon strength and baked light ride in them, and on the kit's spaces floats pack a little smaller |
| Textures | KTX2 with BasisU (`KHR_texture_basisu`). Godot transcodes them to the GPU's own compressed format (BCn on desktop, ETC2/ASTC on phones), so they also take less video memory |
| Names, materials, extras | Kept (`-kn -km -ke`), so `ws:*` hints keep working |
| `WS_material` | gltfpack drops material extensions it does not know, and texture coordinates no texture reads. The packer saves each such material by name, lends every stream it names (`TEXCOORD_1`, ...) a spare texture slot so gltfpack keeps it, and afterwards gives the extension back and the slot up. Packing fails if a stream still goes missing. (Before 0.4.0 the packed samples lost their water shader this way.) |
| OMI extensions | gltfpack drops them; the packer puts node extensions back by node name and restores `OMI_physics_shape`, keeping the meshes of convex and trimesh shapes |

Sky pictures in a skybox (`environment.skybox.image` and the six `cubemap` faces; [sky.md](sky.md)) in PNG or JPEG become KTX2 too, with UASTC (smooth gradients band less than with ETC1S) and mipmaps: each is wrapped in a one-triangle glTF, packed with `-tc -tu`, and taken out again, so no other encoder is needed. `environment.sky`, which v0.1 apps read, is left as it is.

Then it copies the rest of the folder and writes the new `sha256` and `bytes` into `space.json`. The sample plaza (voxels) goes from 11 MB to about 1.8 MB.

Limits: nodes that carry extensions need unique names (unnamed ones are handled). Extensions that refer to other nodes by index (none of the OMI ones a space uses today) are not remapped.

## How the client loads it

`SpaceLoader` reads the GLB's JSON chunk on its worker thread. If the file uses meshopt, core (`webspace::core::glb_decompress`, through `WebspaceGlb`) decodes it into a plain GLB in memory, and Godot imports that. Plain files go straight to Godot. meshoptimizer decodes at several GB/s on desktop CPUs (phone timings are in performance.md), so it adds little to a load; the packed file is what crosses the network and sits in the cache.

## Checks

- CI packs the samples on Linux and Windows, then runs `wsd validate` and the Khronos validator on the packed files.
- GUT `test_packed_space.gd` loads the packed plaza and compares it with the original: nodes, transforms, mesh bounds, colliders, the portal, and that KTX2 textures decode with mipmaps.

## See also

- [performance.md](performance.md): what packing saves at run time
- [voxel-spaces.md](voxel-spaces.md), [authoring.md](authoring.md): making the space first
