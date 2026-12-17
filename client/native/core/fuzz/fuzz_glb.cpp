// libFuzzer target for the meshopt GLB decoder, which reads scene files
// downloaded from any server, and the avatar reader. Seed: a small gltfpack
// -c output.
#include <cstddef>
#include <cstdint>
#include <span>

#include "webspace/core/avatar.hpp"
#include "webspace/core/glb.hpp"

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    const std::span<const uint8_t> in(data, size);
    (void)webspace::core::glb_uses_meshopt(in);
    const auto r = webspace::core::glb_decompress(in);
    // A decoded file must itself be accepted and need no further decoding.
    if (r.ok && webspace::core::glb_uses_meshopt(r.bytes)) __builtin_trap();
    // The avatar reader (v0.2 M9.3) reads the same untrusted files.
    (void)webspace::core::inspect_avatar(in);
    return 0;
}
