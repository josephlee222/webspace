// libFuzzer target for the HTML link scanner and the well-known index reader,
// which read pages from any server.
#include <cstddef>
#include <cstdint>
#include <string_view>

#include "webspace/core/navigator.hpp"

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    const std::string_view s(reinterpret_cast<const char*>(data), size);
    if (auto href = webspace::core::find_webspace_link(s); href && href->empty()) __builtin_trap();
    (void)webspace::core::find_in_index(s, "/a");
    return 0;
}
