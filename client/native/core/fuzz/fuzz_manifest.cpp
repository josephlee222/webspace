// libFuzzer target for Manifest::parse, which reads untrusted bytes from any
// server. Build: cmake -DWEBSPACE_FUZZ=ON with clang; run:
//   fuzz_manifest -max_total_time=60 core/fuzz/corpus/manifest
#include <cstddef>
#include <cstdint>

#include "webspace/core/manifest.hpp"

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    using namespace webspace::core;
    static const Url base = *Url::parse("https://example.com/space/space.json");
    static const Url lan = *Url::parse("http://192.168.1.20:8080/space/space.json");
    const std::span<const uint8_t> bytes(data, size);
    for (const Url* u : {&base, &lan}) {
        auto r = Manifest::parse(bytes, *u);
        if (r.ok()) {
            // Every accepted asset must be on an allowed origin.
            const Manifest& m = *r.manifest;
            if (!m.allows_origin(m.scene.url)) __builtin_trap();
            for (const auto& c : m.chunks) {
                if (!m.allows_origin(c.asset.url) || c.min[0] > c.max[0]) __builtin_trap();
            }
        } else if (r.error == ManifestError::None) {
            __builtin_trap();
        }
    }
    return 0;
}
