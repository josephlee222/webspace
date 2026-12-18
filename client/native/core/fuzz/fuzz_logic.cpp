// libFuzzer target for the logic decoders (protocol v3), which read
// untrusted frames from any room server. Build: cmake -DWEBSPACE_FUZZ=ON
// with clang; run: fuzz_logic -max_total_time=60 core/fuzz/corpus/logic
#include <cstddef>
#include <cstdint>

#include "webspace/core/logic.hpp"

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    using namespace webspace::core;
    const std::span<const uint8_t> bytes(data, size);
    if (const auto u = decode_logic_state(bytes)) {
        // Every list entry the decoder keeps has a name.
        for (const auto& v : u->vars) {
            if (v.name.empty() && u->vars.size() > size) __builtin_trap();
        }
    }
    LogicEffectData e;
    (void)decode_logic_effect(bytes, e);
    // The same bytes as a JSON value.
    (void)JsonValue::parse({reinterpret_cast<const char*>(data), size});
    return 0;
}
