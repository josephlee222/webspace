#pragma once
// Binary glTF (GLB) helpers that run before Godot sees a file.
//
// Godot's importer does not decode EXT_meshopt_compression (plan M5.1), so a
// space packed by tools/pack is turned back into a plain GLB here, on the
// loader's worker thread, and handed to GLTFDocument.append_from_buffer().
// Decoding is fast (GB/s) and the compressed file is what crosses the
// network and sits in the cache.

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace webspace::core {

struct GlbResult {
    bool ok = false;
    std::string error;           // set when !ok
    std::vector<uint8_t> bytes;  // the plain GLB when ok
};

// Most decoded bytes one file may produce (zip-bomb guard), 1 GiB.
inline constexpr size_t kGlbMaxDecodedBytes = size_t{1} << 30;

// The JSON and first BIN chunk of a GLB (views into `glb`).
struct GlbChunks {
    bool ok = false;
    std::string error;  // set when !ok
    std::span<const uint8_t> json;
    std::span<const uint8_t> bin;  // empty when the file has none
};

// Splits a GLB into its chunks, checking the header and every length.
GlbChunks glb_chunks(std::span<const uint8_t> glb);

// True when the GLB's JSON lists EXT_meshopt_compression or
// KHR_meshopt_compression in extensionsUsed. Reads only the header and the
// JSON chunk, so the first 20 + JSON-length bytes of a file are enough.
bool glb_uses_meshopt(std::span<const uint8_t> glb);

// Decodes every meshopt-compressed bufferView into one plain BIN buffer and
// returns a GLB that any glTF 2.0 importer reads:
//  - compressed views are decoded (vertex/index codecs and the OCTAHEDRAL,
//    QUATERNION, EXPONENTIAL and COLOR filters), plain views are copied;
//  - fallback buffers are dropped; all views point at the one BIN buffer;
//  - the meshopt extensions leave extensionsUsed/Required, and
//    KHR_mesh_quantization leaves extensionsRequired: Godot refuses required
//    extensions it does not list, yet reads the quantised integer accessors
//    fine. (Strict validators want it required; the output is meant for
//    Godot's importer only.)
//  - accessor min/max are kept as written; gltfpack computes them before
//    filter rounding, so they can be off by about one quantisation step.
// Files without meshopt come back unchanged.
GlbResult glb_decompress(std::span<const uint8_t> glb);

}  // namespace webspace::core
