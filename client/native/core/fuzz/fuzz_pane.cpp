// libFuzzer target for pane documents (v0.2 M11.1), which the app reads
// from any space's server. Build: cmake -DWEBSPACE_FUZZ=ON with clang;
// run: fuzz_pane -max_total_time=60 core/fuzz/corpus/pane
#include <cstddef>
#include <cstdint>
#include <functional>

#include "webspace/core/pane.hpp"
#include "webspace/proto/contract_generated.h"

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    using namespace webspace::core;
    const auto r = parse_pane_document({data, size});
    if (!r.ok()) {
        if (r.error == PaneError::None) __builtin_trap();
        return 0;
    }
    const PaneDocument& d = *r.document;
    // The limits hold for every document the parser keeps.
    if (d.block_count > webspace::contract::kMaxPaneBlocks || d.texture_width() > webspace::contract::kMaxPaneTexture ||
        d.texture_height() > webspace::contract::kMaxPaneTexture || d.width < webspace::contract::kMinPaneMetres ||
        d.height > webspace::contract::kMaxPaneMetres) {
        __builtin_trap();
    }
    size_t text = d.title.size();
    // depth counts levels that hold blocks: a leaf at the deepest allowed
    // level has an empty child list, which is not a level of its own.
    std::function<void(const std::vector<PaneBlock>&, int)> walk = [&](const std::vector<PaneBlock>& bs, int depth) {
        if (bs.empty()) return;
        if (depth > webspace::contract::kMaxPaneDepth) __builtin_trap();
        for (const auto& b : bs) {
            if (b.kind == PaneBlockKind::Heading || b.kind == PaneBlockKind::Text) text += b.text.size();
            if (b.kind == PaneBlockKind::Choices && (b.number < 1 || b.number > 4)) __builtin_trap();
            // Layout fields (v0.3) are either absent or valid.
            if (b.pad.size() > 4 || (b.width != 0 && (b.width < webspace::contract::kMinPaneWidth || b.width > 1.0)))
                __builtin_trap();
            if (b.kind == PaneBlockKind::Icon && (b.text.empty() || b.number < webspace::contract::kMinPaneIcon ||
                                                  b.number > webspace::contract::kMaxPaneIcon))
                __builtin_trap();
            walk(b.children, depth + 1);
        }
    };
    walk(d.blocks, 1);
    if (text > webspace::contract::kMaxPaneText + 80) __builtin_trap();
    (void)pane_template_bindings({reinterpret_cast<const char*>(data), size});
    return 0;
}
