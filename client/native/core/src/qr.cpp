#include "webspace/core/qr.hpp"

extern "C" {
#include "qrcodegen.h"
}

namespace webspace::core {

QrCode qr_encode(const std::string& text) {
    constexpr int kMaxVersion = 15;  // 77 modules a side
    QrCode out;
    std::vector<uint8_t> temp(qrcodegen_BUFFER_LEN_FOR_VERSION(kMaxVersion));
    std::vector<uint8_t> code(temp.size());
    // encodeText asserts that the text fits its buffer.
    if (text.empty() || text.size() >= temp.size() || text.find('\0') != std::string::npos) return out;
    if (!qrcodegen_encodeText(text.c_str(), temp.data(), code.data(), qrcodegen_Ecc_MEDIUM, qrcodegen_VERSION_MIN,
                              kMaxVersion, qrcodegen_Mask_AUTO, true)) {
        return out;
    }
    out.size = qrcodegen_getSize(code.data());
    out.modules.reserve(static_cast<size_t>(out.size) * static_cast<size_t>(out.size));
    for (int y = 0; y < out.size; ++y) {
        for (int x = 0; x < out.size; ++x) out.modules.push_back(qrcodegen_getModule(code.data(), x, y) ? 1 : 0);
    }
    return out;
}

}  // namespace webspace::core
