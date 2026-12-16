// libFuzzer target for the meshopt GLB decoder, which reads scene files
// downloaded from any server. Seed: a small gltfpack -c output.
#include <cstddef>
#include <cstdint>
#include <span>

#include "webspace/core/glb.hpp"

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    const std::span<const uint8_t> in(data, size);
    (void)webspace::core::glb_uses_meshopt(in);
    const auto r = webspace::core::glb_decompress(in);
    // A decoded file must itself be accepted and need no further decoding.
    if (r.ok && webspace::core::glb_uses_meshopt(r.bytes)) __builtin_trap();
    return 0;
}
